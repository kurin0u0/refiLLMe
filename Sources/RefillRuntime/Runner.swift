import Foundation
import RefillCore

/// Carries out what the engine decides: save first, then act, then report back.
public actor Runner {
    /// What the interface shows.
    public struct Snapshot: Equatable, Sendable {
        public var state: State
        public var settings: Settings
        public var holds: [Agent: Hold]
        public var isWaiting: Bool
    }

    public struct Hooks: Sendable {
        public var now: @Sendable () -> Date
        /// The message for an agent, in the user's language.
        public var message: @Sendable (Agent) -> String
        public var notify: @Sendable (Notice) -> Void
        public var changed: @Sendable (Snapshot) -> Void

        public init(
            now: @escaping @Sendable () -> Date = { Date() },
            message: @escaping @Sendable (Agent) -> String,
            notify: @escaping @Sendable (Notice) -> Void = { _ in },
            changed: @escaping @Sendable (Snapshot) -> Void = { _ in }
        ) {
            self.now = now
            self.message = message
            self.notify = notify
            self.changed = changed
        }
    }

    private var engine: Engine
    private let store: Store
    private let connectors: [Agent: any AgentConnector]
    private let hooks: Hooks
    private var timer: Task<Void, Never>?
    private var listeners: [Task<Void, Never>] = []
    private var lastSnapshot: Snapshot?

    public init(
        contents: Store.Contents, store: Store, connectors: [any AgentConnector], hooks: Hooks, timing: Timing = Timing()
    ) {
        engine = Engine(state: contents.state, settings: contents.settings, timing: timing)
        self.store = store
        self.connectors = Dictionary(uniqueKeysWithValues: connectors.map { ($0.agent, $0) })
        self.hooks = hooks
    }

    public var snapshot: Snapshot {
        var holds: [Agent: Hold] = [:]
        for agent in Agent.allCases { holds[agent] = engine.hold(for: agent) }
        return Snapshot(state: engine.state, settings: engine.settings, holds: holds, isWaiting: engine.isWaiting)
    }

    /// Picks up the saved list and starts listening to the agents.
    public func start() {
        handle(.launched)
        for connector in connectors.values {
            listeners.append(Task { [weak self] in
                for await event in connector.events { await self?.handle(event) }
            })
        }
    }

    public func handle(_ event: Event) {
        let state = engine.state
        let settings = engine.settings
        let effects = engine.handle(event, now: hooks.now())
        var isSaved = true
        do {
            if engine.settings != settings { try store.save(engine.settings) }
            if engine.state != state { try store.save(engine.state) }
        } catch {
            isSaved = false
        }
        for effect in effects { perform(effect, isSaved: isSaved) }
        setTimer()
        let new = snapshot
        if new != lastSnapshot {
            lastSnapshot = new
            hooks.changed(new)
        }
    }

    /// Takes back what is still queued. False when something could not be settled in time.
    public func prepareToQuit(within limit: Duration) async -> Bool {
        handle(.prepareToQuit)
        let deadline = ContinuousClock.now + limit
        while !engine.isSettled, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return engine.isSettled && !engine.state.records.contains {
            $0.phase == .queued || ($0.phase == .attention && $0.reason == .mayStillRun)
        }
    }

    public func stop() {
        timer?.cancel()
        listeners.forEach { $0.cancel() }
        listeners = []
    }

    private func perform(_ effect: Effect, isSaved: Bool) {
        switch effect {
        case .notify(let notice):
            hooks.notify(notice)
        case .ask(let question):
            ask(question, isSaved: isSaved)
        case .wake(let id, let conversation, let quietly):
            guard let connector = connectors[id.agent] else { return }
            Task { await connector.wake(conversation, quietly: quietly) }
        }
    }

    private func ask(_ question: Question, isSaved: Bool) {
        guard let connector = connectors[question.stop.agent] else { return }
        Task {
            let answer: Answer = switch question.kind {
            case .quota:
                .quota(await connector.quota())
            case .movedOn(let since):
                .movedOn(await connector.movedOn(question.conversation, from: question.stop.turn, since: since))
            case .send where !isSaved:
                // Without a record on disk a crash could lead to a second message, so do not send at all.
                .sent(.notStarted("the list could not be saved"))
            case .send:
                .sent(await connector.send(hooks.message(question.stop.agent), to: question.conversation))
            case .look:
                .looked(await connector.findQueued(in: question.conversation))
            case .withdraw(let item):
                .withdrawn(await connector.withdraw(item, from: question.conversation))
            }
            handle(.answer(question.number, answer))
        }
    }

    /// Wakes up when the engine next has something to do. Checks the wall clock at least once a
    /// minute, because the time in between may have been spent asleep.
    private func setTimer() {
        timer?.cancel()
        guard let due = engine.nextDue() else { return }
        let seconds = min(max(due.timeIntervalSince(hooks.now()), 0), 60)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            await self?.handle(.tick)
        }
    }
}
