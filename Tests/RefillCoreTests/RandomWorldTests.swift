import Foundation
import Testing
@testable import RefillCore

/// E18: a small made-up world where anything can go wrong, run thousands of times.
/// It knows the truth the engine can only guess at, so it can count what really happened.
/// Set `WORLDS` to run more of them than usual.
@Suite struct RandomWorldTests {
    static let worlds = ProcessInfo.processInfo.environment["WORLDS"].flatMap(Int.init) ?? 1000

    @Test(arguments: 0..<10)
    func neverSendsTwice(part: Int) async {
        for seed in stride(from: part, to: Self.worlds, by: 10) {
            var world = World(seed: UInt64(seed))
            world.run(steps: 250)
            world.calmDown()
            #expect(world.problems.isEmpty, "seed \(seed): \(world.problems)")
            // Let the tests that watch the clock have a turn.
            await Task.yield()
        }
    }
}

struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private struct World {
    struct Conversation {
        var stop: QuotaStop?
        /// What is still in the queue: our messages, each with the stop it was sent for, and the user's.
        var queue: [(item: String, stop: StopID?)] = []
        var ours: [String] { queue.filter { $0.stop != nil }.map(\.item) }
        var isLoaded: Bool
        var lastTurn: NewTurn?
    }

    enum Coming {
        /// On its way to the engine.
        case event(Event)
        /// The command is about to run.
        case command(StopID, String, Int)
        /// The command puts its message in the queue.
        case message(String, StopID, String)
        /// The same for the connection test.
        case testMessage(String, String)
    }

    var random: SplitMix
    var engine: Engine
    var now = Bench.start
    var conversations: [String: Conversation] = [:]
    var pending: [(at: Date, what: Coming)] = []
    var problems: [String] = []
    /// How often a message for this stop entered the queue and was not taken back, and how often it became a turn.
    var entered: [StopID: Int] = [:]
    var ran: [StopID: Int] = [:]
    var askedByUser: Set<StopID> = []
    /// The conversation the connection test is busy with, and its message.
    var test: (key: String, item: String)?
    /// The turns its messages have started.
    var testTurns: Set<String> = []
    /// Which stop a look into the queue was for.
    var looks: [Int: StopID] = [:]
    /// When each stop was last looked up for new turns.
    var checkedAt: [StopID: Date] = [:]
    var quotaIsBackAt = Bench.start
    var names = 0
    var isCalm = false

    init(seed: UInt64) {
        random = SplitMix(state: seed)
        var settings = Settings()
        settings.setUpAt = Bench.start - 60
        settings.fullAccess = Bool.random(using: &random) ? .continueToo : .undecided
        engine = Engine(settings: settings)
        for name in ["a", "b", "c"] {
            conversations[name] = Conversation(isLoaded: Bool.random(using: &random))
        }
    }

    mutating func chance(_ percent: Int) -> Bool { Int.random(in: 0..<100, using: &random) < percent }

    mutating func name(_ prefix: String) -> String {
        names += 1
        return "\(prefix)\(names)"
    }

    mutating func run(steps: Int) {
        for _ in 0..<steps {
            step()
            check()
        }
    }

    /// Everything works from here on. Nothing may be left hanging.
    mutating func calmDown() {
        isCalm = true
        feed(.setPaused(false))
        engine.surroundings = Surroundings()
        feed(.blocked(.codex, nil))
        for key in conversations.keys { conversations[key]?.isLoaded = true }
        for _ in 0..<80 {
            pass(3600)
            check()
        }
        for record in engine.state.records where record.phase.isBusy || record.phase == .withdrawing || record.phase == .queued {
            problems.append("\(record.id.turn) still \(record.phase)")
        }
    }

    // MARK: Things that happen

    mutating func step() {
        switch Int.random(in: 0..<100, using: &random) {
        case 0..<14: conversationStops()
        case 14..<19: userSendsSomething()
        case 19..<24: userClicks()
        case 24..<27: feed(.setPaused(chance(50)))
        case 27..<32: changeSurroundings()
        case 32..<36: restart()
        case 36..<40:
            if let key = conversations.keys.sorted().randomElement(using: &random) { conversations[key]?.isLoaded.toggle() }
        case 40..<42:
            var settings = engine.settings
            settings.fullAccess = chance(50) ? .continueToo : .remindOnly
            settings.continuesAfterWeekly = chance(30)
            feed(.changeSettings(settings))
        case 42..<46: userTests()
        case 46..<70: pass(Double.random(in: 0...20, using: &random))
        case 70..<92: pass(Double.random(in: 20...900, using: &random))
        default: pass(Double.random(in: 900...20_000, using: &random))
        }
    }

    mutating func conversationStops() {
        guard let key = conversations.keys.sorted().randomElement(using: &random), conversations[key]?.stop == nil else { return }
        // A stop is always the end of the newest turn.
        let turn = conversations[key]?.lastTurn?.id ?? name("t")
        let isWeekly = chance(10)
        quotaIsBackAt = now + (isWeekly ? 200_000 : Double.random(in: 5...18_000, using: &random))
        let stop = QuotaStop(
            id: .turn(turn), conversation: key, title: key, stoppedAt: now, window: isWeekly ? .weekly : .fiveHour,
            resetsAt: quotaIsBackAt, access: [.limited, .limited, .full, .unreadable].randomElement(using: &random)!
        )
        conversations[key]?.stop = stop
        later(.stopped(stop), within: 30)
    }

    mutating func userSendsSomething() {
        guard let key = conversations.keys.sorted().randomElement(using: &random) else { return }
        if chance(30) {
            let item = name("mine")
            conversations[key]?.queue.append((item, nil))
        } else {
            startTurn(key, NewTurn(id: name("u"), startedAt: now, starter: chance(80) ? .user : .unknown))
        }
    }

    mutating func userClicks() {
        guard let record = engine.state.records.randomElement(using: &random) else { return }
        switch Int.random(in: 0..<3, using: &random) {
        case 0: feed(.skip(record.id))
        case 1:
            if record.phase == .remindOnly { askedByUser.insert(record.id) }
            feed(.continueAfterReset(record.id))
        default:
            if [.waiting, .remindOnly, .attention].contains(record.phase), !engine.state.isPaused { askedByUser.insert(record.id) }
            feed(.continueNow(record.id))
        }
    }

    /// Uses the test button. The runner only lets it have a conversation that is free.
    mutating func userTests() {
        guard test == nil, let key = conversations.keys.sorted().randomElement(using: &random), engine.state.isFree(key, of: .codex)
        else { return }
        let item = name("test")
        test = (key, item)
        feed(.test(.codex, conversation: key, .begins))
        feed(.test(.codex, conversation: key, .sends))
        later(.testMessage(item, key), within: 30)
        pending.append((now + Double.random(in: 30...200, using: &random), .event(.test(.codex, conversation: key, .ends))))
    }

    mutating func changeSurroundings() {
        var new = Surroundings()
        new.isOnline = chance(70)
        new.isOnPower = chance(70)
        new.isLidClosed = chance(30)
        engine.surroundings = new
        feed(.blocked(.codex, chance(15) ? .otherTool("x") : nil))
    }

    /// The app quits or crashes. Whatever was on its way back is lost.
    mutating func restart() {
        if chance(50) { feed(.setQuitting(true)) }
        pending = pending.compactMap { coming in
            switch coming.what {
            case .event(.stopped): coming
            // The command outlives the app, but not by much.
            case .message, .testMessage: (min(coming.at, now + Double.random(in: 0...20, using: &random)), coming.what)
            case .event, .command: nil
            }
        }
        test = nil
        var state = State()
        do {
            state = try JSONDecoder().decode(State.self, from: JSONEncoder().encode(engine.state))
        } catch {
            problems.append("state does not survive saving: \(error)")
        }
        engine = Engine(state: state, settings: engine.settings, surroundings: engine.surroundings, blocks: engine.blocks)
        feed(.launched)
        // The log scan at launch reports the newest turn of every conversation again.
        for (key, conversation) in conversations.sorted(by: { $0.key < $1.key }) {
            if let turn = conversation.lastTurn { feed(.turnStarted(.codex, conversation: key, turn)) }
            if let stop = conversation.stop { feed(.stopped(stop)) }
        }
        feed(.caughtUp(.codex))
    }

    // MARK: Time

    mutating func pass(_ seconds: Double) {
        let end = now + seconds
        while true {
            let next = [pending.map(\.at).min(), engine.nextDue()].compactMap { $0 }.min()
            guard let next, next <= end else { break }
            now = max(now, next)
            if let index = pending.indices.filter({ pending[$0].at <= now }).min(by: { pending[$0].at < pending[$1].at }) {
                switch pending.remove(at: index).what {
                case .event(.test(_, let key, .ends)): endTest(key)
                case .event(.answer(let number, .looked(.unreadable(let reason)))):
                    let record = looks[number].flatMap { engine.record($0) }
                    feed(.answer(number, .looked(.unreadable(reason))))
                    // A turn that a queued message has started is then taken for ours. When it was the user's, ours is
                    // out of sight: it runs once more, but nothing is sent again for it.
                    if let record, record.phase == .looking, record.newTurn?.starter == .queue,
                       engine.record(record.id)?.outcome == .continued { loseSight(of: record.stop.conversation) }
                case .event(let event): feed(event)
                case .command(let id, let key, let number): run(id, key, number)
                case .message(let item, let id, let key): enter(item, id, key)
                case .testMessage(let item, let key):
                    if conversations[key]?.ours.isEmpty == false { problems.append("\(item) queued next to a real message") }
                    conversations[key]?.queue.append((item, nil))
                }
            } else {
                let before = engine.state
                feed(.tick)
                if engine.state == before {
                    problems.append("tick at its own due time changed nothing")
                    return
                }
            }
        }
        now = end
        feed(.tick)
        takeFromQueues()
    }

    mutating func later(_ event: Event, within seconds: Double) { later(.event(event), within: seconds) }

    mutating func later(_ what: Coming, within seconds: Double) {
        pending.append((now + Double.random(in: 0...seconds, using: &random), what))
    }

    /// Takes the message back if it still waits. That does not always work.
    mutating func endTest(_ key: String) {
        if isCalm || chance(70) { clearTest(key) }
        test = nil
        feed(.test(.codex, conversation: key, .ends))
    }

    mutating func clearTest(_ key: String) {
        conversations[key]?.queue.removeAll { $0.item.hasPrefix("test") }
        feed(.test(.codex, conversation: key, .isGone))
    }

    mutating func feed(_ event: Event) {
        for effect in engine.handle(event, now: now) { perform(effect) }
    }

    // MARK: The agent

    mutating func startTurn(_ key: String, _ turn: NewTurn) {
        conversations[key]?.stop = nil
        conversations[key]?.lastTurn = turn
        // The log can lag behind.
        later(.turnStarted(.codex, conversation: key, turn), within: chance(15) ? 600 : 5)
    }

    /// Loaded conversations run the oldest message in their queue.
    mutating func takeFromQueues() {
        for key in conversations.keys.sorted() {
            guard let conversation = conversations[key], conversation.isLoaded, !conversation.queue.isEmpty else { continue }
            let message = conversations[key]!.queue.removeFirst()
            if let stop = message.stop { ran[stop, default: 0] += 1 }
            let turn = NewTurn(id: name("q"), startedAt: now, starter: chance(80) ? .queue : .unknown)
            if message.item.hasPrefix("test") { testTurns.insert(turn.id) }
            startTurn(key, turn)
        }
    }

    mutating func perform(_ effect: Effect) {
        let isBroken = !isCalm && chance(12)
        switch effect {
        case .ask(let question):
            let (id, key, number) = (question.stop, question.conversation, question.number)
            switch question.kind {
            case .quota:
                if isBroken { if chance(50) { later(.answer(number, .quota(.unreadable("x"))), within: 40) }; return }
                let answer = now >= quotaIsBackAt ? QuotaAnswer.available : .exhausted(.fiveHour, resetsAt: quotaIsBackAt)
                later(.answer(number, .quota(answer)), within: 2)
            case .movedOn:
                // Like the runner: what a test has left goes first.
                if engine.state.tests[key] != nil {
                    let isThere = conversations[key]?.queue.contains { $0.item.hasPrefix("test") } == true
                    if !isBroken { clearTest(key) }
                    if isBroken || !isThere { return later(.answer(number, .movedOn(.unreadable("test"))), within: 40) }
                }
                checkedAt[id] = now
                if isBroken { if chance(50) { later(.answer(number, .movedOn(.unreadable("x"))), within: 40) }; return }
                let turn = conversations[key]?.lastTurn
                let answer = turn.map { $0.id != id.turn } == true ? MovedOnAnswer.yes(turn!) : .no
                let isSlow = chance(20)
                later(.answer(number, .movedOn(answer)), within: isSlow ? 170 : 0.5)
                if isSlow, !isCalm, chance(40) {
                    // The user pauses, goes on by hand and resumes before the answer is there. It is out of date by then.
                    later(.setPaused(true), within: 0)
                    startTurn(key, NewTurn(id: name("u"), startedAt: now, starter: .user))
                    later(.setPaused(false), within: 20)
                }
            case .send:
                checkAllowed(id, key)
                pending.append((now + (chance(20) ? Double.random(in: 0...15, using: &random) : 0.2), .command(id, key, number)))
            case .look:
                looks[number] = id
                if isBroken { return later(.answer(number, .looked(.unreadable("x"))), within: 5) }
                let item = conversations[key]?.ours.first
                later(.answer(number, .looked(item.map { .found(item: $0) } ?? .missing)), within: 1)
            case .withdraw(let item):
                if isBroken {
                    later(.answer(number, .withdrawn(.failed("x"))), within: 5)
                    return
                }
                let index = conversations[key]?.queue.firstIndex { $0.stop != nil && (item == nil || $0.item == item) }
                if let index, let stop = conversations[key]?.queue.remove(at: index).stop { entered[stop, default: 0] -= 1 }
                later(.answer(number, .withdrawn(index == nil ? .gone : .withdrawn)), within: 1)
            }
        case .wake(_, let key, _):
            if isCalm || chance(60) { conversations[key]?.isLoaded = true }
        case .notify:
            break
        }
    }

    /// Our message stays in the queue, and from now on it counts as one of the user's.
    mutating func loseSight(of key: String) {
        guard let index = conversations[key]?.queue.firstIndex(where: { $0.stop != nil }) else { return }
        conversations[key]?.queue[index].stop = nil
    }

    mutating func enter(_ item: String, _ id: StopID, _ key: String) {
        if conversations[key]?.queue.contains(where: { $0.item.hasPrefix("test") }) == true {
            problems.append("\(id.turn) queued next to a test message")
        }
        if let last = conversations[key]?.lastTurn?.id, last != id.turn, testTurns.contains(last) {
            problems.append("\(id.turn) queued although a test message has run")
        }
        conversations[key]?.queue.append((item, id))
        entered[id, default: 0] += 1
    }

    mutating func run(_ id: StopID, _ key: String, _ number: Int) {
        guard engine.isWanted(number) else { return later(.answer(number, .sent(.notStarted("not wanted"))), within: 0) }
        let item = name("m")
        /// The message goes out at some moment before the answer, or not at all.
        func finish(_ result: SendResult, after seconds: Double, sends: Bool, in world: inout World) {
            let end = world.now + seconds
            if sends {
                let at = world.now + (world.chance(30) ? Double.random(in: 0...seconds, using: &world.random) : 0)
                world.pending.append((at, .message(item, id, key)))
            }
            world.pending.append((end, .event(.answer(number, .sent(result)))))
        }
        switch isCalm ? 99 : Int.random(in: 0..<100, using: &random) {
        case 0..<8: finish(.notStarted("x"), after: 1, sends: false, in: &self)
        case 8..<14: finish(.failed("x"), after: 1, sends: false, in: &self)
        case 14..<22: finish(.failed("x"), after: 1, sends: true, in: &self)
        case 22..<27: finish(.unclear("x"), after: 120, sends: false, in: &self)
        case 27..<36: finish(.unclear("x"), after: 120, sends: true, in: &self)
        default: finish(.queued(item: chance(80) ? item : nil), after: 2, sends: true, in: &self)
        }
    }

    // MARK: What must always hold

    mutating func checkAllowed(_ id: StopID, _ key: String) {
        guard let record = engine.record(id) else { return problems.append("\(id.turn) sent without a record") }
        if let turn = conversations[key]?.lastTurn, turn.id != id.turn, turn.startedAt < checkedAt[id] ?? .distantPast {
            problems.append("\(id.turn) sent although the conversation had moved on")
        }
        if engine.hold(for: .codex) != nil { problems.append("\(id.turn) sent while held back") }
        if test?.key == key { problems.append("\(id.turn) sent during a test") }
        if record.phase != .sending { problems.append("\(id.turn) sent before it was written down") }
        guard !askedByUser.contains(id) else { return }
        if record.stop.access == .unreadable { problems.append("\(id.turn) sent with unreadable access") }
        if record.stop.access == .full, engine.settings.fullAccess != .continueToo { problems.append("\(id.turn) sent with full access") }
        if record.stop.window == .weekly, !engine.settings.continuesAfterWeekly { problems.append("\(id.turn) sent after a weekly stop") }
    }

    mutating func check() {
        for (id, count) in ran where count > 1 { problems.append("\(id.turn) ran \(count) times") }
        for (id, count) in entered where count > 1 && !askedByUser.contains(id) { problems.append("\(id.turn) queued \(count) times") }
        for (key, conversation) in conversations where !conversation.ours.isEmpty {
            // Two would both run. And one that nobody remembers runs without anyone knowing.
            if conversation.ours.count > 1 { problems.append("\(conversation.ours.count) messages in the queue of \(key)") }
            if !engine.state.records.contains(where: { $0.stop.conversation == key && $0.mayHaveMessageOut }) {
                problems.append("forgot \(conversation.ours[0]) in the queue of \(key)")
            }
        }
        let asking = engine.state.records.count { [.askingQuota, .checking, .sending].contains($0.phase) }
        if asking > 1 { problems.append("\(asking) at once") }
        if problems.count > 5 { problems = Array(problems.prefix(5)) }
    }
}
