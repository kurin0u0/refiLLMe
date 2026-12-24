import Foundation
import RefillCore

/// Carries out what the engine decides: save first, then act, then report back.
public actor Runner {
    /// What the interface shows.
    public struct Snapshot: Equatable, Sendable {
        public var state: State
        public var settings: Settings
        public var holds: [Agent: Hold]
        /// The Mac should not fall asleep now.
        public var needsAwake: Bool
        public var isOnPower: Bool
        /// False when the last change could not be written to disk. Tried again until it works.
        public var isSaved: Bool

        public init(
            state: State = State(), settings: Settings = Settings(), holds: [Agent: Hold] = [:], needsAwake: Bool = false,
            isOnPower: Bool = true, isSaved: Bool = true
        ) {
            self.state = state
            self.settings = settings
            self.holds = holds
            self.needsAwake = needsAwake
            self.isOnPower = isOnPower
            self.isSaved = isSaved
        }
    }

    public struct Hooks: Sendable {
        public var now: @Sendable () -> Date
        /// Asked before every decision, because nobody tells when the lid is closed or the plug is pulled.
        public var surroundings: @Sendable () -> Surroundings
        /// The message for an agent, in the user's language.
        public var message: @Sendable (Agent) -> String
        public var notify: @Sendable (Notice) -> Void
        public var changed: @Sendable (Snapshot) -> Void
        /// Told what happens, one line at a time. Without names or anything from a conversation.
        public var log: @Sendable (String) -> Void

        public init(
            now: @escaping @Sendable () -> Date = { Date() },
            surroundings: @escaping @Sendable () -> Surroundings = { Surroundings() },
            message: @escaping @Sendable (Agent) -> String,
            notify: @escaping @Sendable (Notice) -> Void = { _ in },
            changed: @escaping @Sendable (Snapshot) -> Void = { _ in },
            log: @escaping @Sendable (String) -> Void = { _ in }
        ) {
            self.now = now
            self.surroundings = surroundings
            self.message = message
            self.notify = notify
            self.changed = changed
            self.log = log
        }
    }

    private var engine: Engine
    private let store: Store
    private let connectors: [Agent: any AgentConnector]
    private let hooks: Hooks
    private var timer: Task<Void, Never>?
    private var listeners: [Task<Void, Never>] = []
    private var lastSnapshot: Snapshot?
    /// Conversations a test is at work in, or where what it has left is being taken back.
    private var tested: Set<String> = []
    /// What is on disk.
    private var savedState: State
    private var savedSettings: Settings
    private var isSaved = true

    public init(
        contents: Store.Contents, store: Store, connectors: [any AgentConnector], hooks: Hooks, timing: Timing = Timing()
    ) {
        engine = Engine(state: contents.state, settings: contents.settings, timing: timing)
        savedState = contents.state
        savedSettings = contents.settings
        self.store = store
        self.connectors = Dictionary(uniqueKeysWithValues: connectors.map { ($0.agent, $0) })
        self.hooks = hooks
    }

    public var snapshot: Snapshot {
        var holds: [Agent: Hold] = [:]
        for agent in Agent.allCases { holds[agent] = engine.hold(for: agent) }
        return Snapshot(
            state: engine.state, settings: engine.settings, holds: holds, needsAwake: engine.needsAwake,
            isOnPower: engine.surroundings.isOnPower, isSaved: isSaved
        )
    }

    /// Picks up the saved list and starts listening to the agents. Has to come before any other event:
    /// what was half done when the app went down is only sorted out here.
    public func start(with blocks: [Agent: Block] = [:]) {
        handle(.launched)
        for (agent, block) in blocks { handle(.blocked(agent, block)) }
        for connector in connectors.values {
            listeners.append(Task { [weak self] in
                for await event in connector.events { await self?.handle(event) }
            })
        }
    }

    public func handle(_ event: Event) {
        let before = engine
        engine.surroundings = hooks.surroundings()
        let effects = engine.handle(event, now: hooks.now())
        save()
        log(event, effects, since: before)
        effects.forEach(perform)
        setTimer()
        let new = snapshot
        if new != lastSnapshot {
            lastSnapshot = new
            hooks.changed(new)
        }
    }

    /// Whatever could not be written is tried again with the next event.
    private func save() {
        let wasSaved = isSaved
        isSaved = true
        do {
            if engine.settings != savedSettings { try store.save(engine.settings); savedSettings = engine.settings }
        } catch { isSaved = false }
        do {
            if engine.state != savedState { try store.save(engine.state); savedState = engine.state }
        } catch { isSaved = false }
        if isSaved != wasSaved { hooks.log(isSaved ? "saved again" : "could not be saved") }
    }

    private func log(_ event: Event, _ effects: [Effect], since before: Engine) {
        if lastSnapshot == nil || engine.surroundings != before.surroundings { hooks.log(LogText.surroundings(engine.surroundings)) }
        let isOurs = switch event {
        // Conversations that never stopped are none of our business.
        case .turnStarted(_, let conversation, _), .turnEnded(_, let conversation, _):
            engine.state.records.contains { $0.stop.conversation == conversation }
        default: true
        }
        if isOurs, let text = LogText.event(event) { hooks.log(text) }
        let old = Dictionary(before.state.records.map { ($0.stop.id, LogText.record($0)) }) { $1 }
        for record in engine.state.records {
            let text = LogText.record(record)
            if old[record.stop.id] != text { hooks.log(text) }
        }
        for effect in effects { hooks.log(LogText.effect(effect)) }
    }

    /// What quitting would leave behind.
    public enum Leftover: Equatable, Sendable {
        /// It could not be taken back, or not in time. It may still run while refiLLMe is closed.
        case message
        case unsavedList
    }

    /// Takes back what is still queued. Anything left over is for the user to know; `.setQuitting(false)` if they stay.
    public func prepareToQuit(within limit: Duration) async -> Leftover? {
        handle(.setQuitting(true))
        // A test at work does that by itself. What an earlier one could not take back gets another try.
        for conversation in engine.state.tests.keys where tested.insert(conversation).inserted {
            Task {
                _ = await whyTestRemains(in: conversation)
                tested.remove(conversation)
            }
        }
        let deadline = ContinuousClock.now + limit
        while !engine.isSettled || !tested.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        let isMessageLeft = !engine.isSettled || !engine.state.tests.isEmpty || engine.state.records.contains {
            $0.isPending && ($0.phase == .queued || ($0.phase == .attention && $0.reason == .mayStillRun))
        }
        return isMessageLeft ? .message : isSaved ? nil : .unsavedList
    }

    /// The connection test. While it has a conversation, nothing is continued there, and its message is written down
    /// before it goes out, just like a real one.
    public func test(
        _ message: String, in conversation: String, of agent: Agent, with test: ConnectionTest = ConnectionTest(),
        isWanted: @escaping @Sendable () async -> Bool = { true }, report: @escaping @Sendable (ConnectionTest.Progress) -> Void
    ) async {
        guard let connector = connectors[agent] else { return }
        guard engine.state.isFree(conversation, of: agent), tested.insert(conversation).inserted else {
            return report(.stuck(at: .quota, .inList))
        }
        defer { tested.remove(conversation) }
        handle(.test(agent, conversation: conversation, .begins))
        let end = await test.run(message, in: conversation, through: connector, isWanted: isWanted, isSettled: {
            await self.isTestSettled(in: conversation)
        }, mayGoOut: {
            await self.mayTest(agent)
        }, writeDown: {
            await self.writeDownTest(in: conversation, of: agent)
        }, report: report)
        if end.leavesNothing { handle(.test(agent, conversation: conversation, .isGone)) }
        handle(.test(agent, conversation: conversation, .ends))
    }

    /// Another tool may have turned up since the button was pressed, or the Mac may be about to sleep. Or the app is quitting.
    private func mayTest(_ agent: Agent) -> Bool {
        engine.surroundings = hooks.surroundings()
        return !engine.isQuitting && engine.obstacle(for: agent) == nil && !engine.settings.unmanaged.contains(agent)
    }

    private func isTestSettled(in conversation: String) -> Bool {
        engine.testSettles(in: conversation).map { $0 <= hooks.now() } ?? true
    }

    /// False when the note is not on disk. Then nothing goes out, so it is dropped again, unless an earlier message still is out.
    private func writeDownTest(in conversation: String, of agent: Agent) -> Bool {
        let isFirst = engine.state.tests[conversation] == nil
        handle(.test(agent, conversation: conversation, .sends))
        if isSaved { return true }
        if isFirst { handle(.test(agent, conversation: conversation, .isGone)) }
        return false
    }

    /// Takes back what a test has left in the queue. Nil when nothing of it can run any more.
    private func whyTestRemains(in conversation: String) async -> String? {
        guard let agent = engine.state.tests[conversation]?.agent, let connector = connectors[agent] else { return nil }
        let result = await connector.withdraw(nil, from: conversation)
        if case .failed(let reason) = result { return reason }
        guard result == .withdrawn || isTestSettled(in: conversation) else { return "the message of a test can still turn up" }
        handle(.test(agent, conversation: conversation, .isGone))
        // The agent may have taken it just now, and then its turn is about to show up.
        return result == .gone ? "the message of a test has left the queue" : nil
    }

    public func stop() {
        timer?.cancel()
        listeners.forEach { $0.cancel() }
        listeners = []
    }

    private func perform(_ effect: Effect) {
        switch effect {
        case .notify(let notice):
            hooks.notify(notice)
        case .ask(let question):
            ask(question)
        case .wake(let id, let conversation, let quietly):
            guard let connector = connectors[id.agent] else { return }
            Task { await connector.wake(conversation, quietly: quietly) }
        }
    }

    private func ask(_ question: Question) {
        guard let connector = connectors[question.stop.agent] else { return }
        let isSaved = isSaved
        Task {
            let answer: Answer = switch question.kind {
            case .quota:
                .quota(await connector.quota())
            case .movedOn(let since):
                // What a test has left goes first, or it could still start a turn after the answer.
                if let reason = await whyTestRemains(in: question.conversation) {
                    .movedOn(.unreadable(reason))
                } else {
                    .movedOn(await connector.movedOn(question.conversation, from: question.stop.turn, since: since))
                }
            case .send where !isSaved:
                // Without a record on disk a crash could lead to a second message, so do not send at all.
                .sent(.notStarted("the list could not be saved"))
            case .send:
                .sent(await connector.send(hooks.message(question.stop.agent), to: question.conversation) {
                    await self.isStillWanted(question.number)
                })
            case .look:
                .looked(await connector.findQueued(in: question.conversation))
            case .withdraw(let item):
                .withdrawn(await connector.withdraw(item, from: question.conversation))
            }
            handle(.answer(question.number, answer))
        }
    }

    /// Asked right before the command runs. Getting that far can take a while, for example when Codex was updated.
    private func isStillWanted(_ number: Int) -> Bool {
        engine.surroundings = hooks.surroundings()
        return engine.isWanted(number)
    }

    /// Wakes up when the engine next has something to do. Looks at the clock and at the Mac at least once a
    /// minute, because the time in between may have been spent asleep, and because power or network may be back.
    private func setTimer() {
        timer?.cancel()
        let due = engine.nextDue()
        guard due != nil || engine.needsAwake || !isSaved else { return }
        let seconds = min(max((due ?? .distantFuture).timeIntervalSince(hooks.now()), isSaved ? 0 : 1), isSaved ? 60 : 10)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            await self?.handle(.tick)
        }
    }
}
