import Foundation
import RefillCore
import Testing
@testable import RefillRuntime

/// Plays a conversation: what happens to a message, seen from outside.
private actor PlayedAgent: AgentConnector {
    nonisolated let agent = Agent.codex
    nonisolated let events = AsyncStream<Event> { $0.finish() }

    var quotaAnswer = QuotaAnswer.available
    var sendResult = SendResult.queued(item: "q1")
    var withdrawResult = WithdrawResult.withdrawn
    var isInQueue = true
    /// Before anything is sent.
    var waiting = QueueAnswer.missing
    /// One per look, the last one for ever.
    var turns: [LastTurn] = [.turn(id: "old", .completed)]
    /// The new turn is theirs, and the message stays in the queue.
    var isUserFaster = false
    /// While the command runs.
    var onSend: @Sendable () async -> Void = {}
    private(set) var calls: [String] = []

    init(_ change: (isolated PlayedAgent) -> Void = { _ in }) async { change(self) }

    func set(quota: QuotaAnswer) { quotaAnswer = quota }
    func set(send: SendResult, isInQueue: Bool = true) { (sendResult, self.isInQueue) = (send, isInQueue) }
    func set(waiting: QueueAnswer) { self.waiting = waiting }
    func set(withdraw: WithdrawResult) { withdrawResult = withdraw }
    func set(turns: [LastTurn], isUserFaster: Bool = false) { (self.turns, self.isUserFaster) = (turns, isUserFaster) }
    func whenSending(_ action: @escaping @Sendable () async -> Void) { onSend = action }

    func quota() async -> QuotaAnswer { quotaAnswer }
    func movedOn(_: String, from _: String, since _: Date) async -> MovedOnAnswer { .no }

    func send(_ text: String, to conversation: String, ifWanted: @Sendable () async -> Bool) async -> SendResult {
        guard await ifWanted() else { return .notStarted("no longer wanted") }
        calls.append("send \(conversation) \(text)")
        await onSend()
        return sendResult
    }

    func findQueued(in _: String) async -> QueueAnswer {
        guard calls.contains(where: { $0.hasPrefix("send") }) else { return waiting }
        return isInQueue ? .found(item: "q1") : .missing
    }

    func withdraw(_ item: String?, from conversation: String) async -> WithdrawResult {
        calls.append("withdraw \(conversation) \(item ?? "?")")
        return withdrawResult
    }

    func wake(_ conversation: String, quietly: Bool) async { calls.append(quietly ? "wake quietly" : "wake") }
    func idleConversations() async -> [Conversation] { [] }
    func lastTurn(of _: String) async -> LastTurn {
        let turn = turns.count > 1 ? turns.removeFirst() : turns[0]
        if case .turn(id: "new", _) = turn, !isUserFaster { (isInQueue, waiting) = (false, .missing) }
        return turn
    }
}

private final class Notes: @unchecked Sendable {
    private let lock = NSLock()
    private var progress: [ConnectionTest.Progress] = []
    private var time = Date(timeIntervalSince1970: 1_800_000_000)

    func add(_ new: ConnectionTest.Progress) { lock.withLock { progress.append(new) } }
    var all: [ConnectionTest.Progress] { lock.withLock { progress } }
    /// Every look at the clock takes four seconds, so that nobody has to wait for three minutes.
    func now() -> Date { lock.withLock { time += 4; return time } }
}

@Suite("10.1: the test button")
struct ConnectionTestTests {
    private let agent: PlayedAgent
    private let notes = Notes()

    init() async { agent = await PlayedAgent() }

    private func run(
        isWanted: @escaping @Sendable () async -> Bool = { true }, isSettled: @escaping @Sendable () async -> Bool = { true }
    ) async -> [ConnectionTest.Progress] {
        var test = ConnectionTest()
        test.interval = .milliseconds(1)
        test.now = { [notes] in notes.now() }
        await test.run("hello", in: "c1", through: agent, isWanted: isWanted, isSettled: isSettled) { [notes] in notes.add($0) }
        return notes.all
    }

    @Test("All the way through")
    func passes() async {
        await agent.set(turns: [.turn(id: "old", .completed), .turn(id: "old", .completed), .turn(id: "new", .running), .turn(id: "new", .completed)])
        let progress = await run()
        #expect(progress.dropLast() == [.at(.quota), .at(.send), .at(.start), .at(.answer)])
        guard case .passed(let seconds) = progress.last else { Issue.record("did not pass: \(progress)"); return }
        #expect(seconds > 0)
        #expect(await agent.calls == ["send c1 hello"])
    }

    @Test("A message from an earlier test still waits: that one will do")
    func alreadyWaiting() async {
        await agent.set(waiting: .found(item: "q0"))
        await agent.set(turns: [.turn(id: "old", .completed), .turn(id: "new", .completed)])
        guard case .passed = await run(isSettled: { false }).last else { Issue.record("did not pass"); return }
        #expect(await agent.calls.isEmpty)

        await agent.set(waiting: .found(item: "q0"))
        await agent.set(turns: [.turn(id: "old", .completed)])
        #expect(await run().last == .stuck(at: .start, .notStarted(isTakenBack: true)))
        #expect(await agent.calls == ["wake quietly", "wake", "withdraw c1 q0"])
    }

    @Test("The user starts a turn before the message is taken", arguments: [
        (.withdrawn, .stuck(at: .start, .busy)), (.failed("x"), .stuck(at: .start, .notStarted(isTakenBack: false))),
    ] as [(WithdrawResult, ConnectionTest.Progress)])
    func userIsFaster(result: WithdrawResult, expected: ConnectionTest.Progress) async {
        await agent.set(turns: [.turn(id: "old", .completed), .turn(id: "new", .completed)], isUserFaster: true)
        await agent.set(withdraw: result)
        #expect(await run().last == expected)
        #expect(await agent.calls == ["send c1 hello", "withdraw c1 q1"])
    }

    @Test("Without a note on disk nothing is sent")
    func notSaved() async {
        var test = ConnectionTest()
        test.now = { [notes] in notes.now() }
        #expect(await test.run("hello", in: "c1", through: agent, writeDown: { false }) { _ in } == .stuck(at: .send, .notSaved))
        #expect(await agent.calls.isEmpty)
    }

    @Test("What an earlier test has sent can still turn up: nothing is sent, and no note is made")
    func unsettled() async {
        var test = ConnectionTest()
        test.now = { [notes] in notes.now() }
        let end = await test.run(
            "hello", in: "c1", through: agent, isSettled: { false }, writeDown: { Issue.record("wrote a note"); return true }
        ) { _ in }
        #expect(end == .stuck(at: .send, .unsettled))
        #expect(await agent.calls.isEmpty)
    }

    @Test("Without a look into the queue nothing is sent, and no note is made")
    func queueUnreadable() async {
        await agent.set(waiting: .unreadable("x"))
        var test = ConnectionTest()
        test.now = { [notes] in notes.now() }
        let end = await test.run("hello", in: "c1", through: agent, writeDown: { Issue.record("wrote a note"); return true }) { _ in }
        #expect(end == .stuck(at: .send, .conversationUnreadable))
        #expect(await agent.calls.isEmpty)
    }

    @Test("Whether the queue has been seen without a message of the test")
    func leavesNothing() {
        let clean: [ConnectionTest.Progress] = [
            .passed(after: 1), .stuck(at: .send, .notSent), .stuck(at: .send, .cancelled), .stuck(at: .send, .notStarted(isTakenBack: true)),
            .stuck(at: .send, .tooSlow), .stuck(at: .start, .busy), .stuck(at: .start, .cancelled), .stuck(at: .answer, .tooSlow),
        ]
        #expect(clean.filter { !$0.leavesNothing } == [])
        let unclear: [ConnectionTest.Progress] = [
            .at(.start), .stuck(at: .quota, .quotaUnreadable), .stuck(at: .quota, .inList), .stuck(at: .send, .busy), .stuck(at: .send, .notSaved),
            .stuck(at: .send, .interrupted), .stuck(at: .send, .conversationUnreadable), .stuck(at: .send, .unsettled),
            .stuck(at: .send, .notStarted(isTakenBack: false)), .stuck(at: .start, .notStarted(isTakenBack: false)),
        ]
        #expect(unclear.filter(\.leavesNothing) == [])
    }

    @Test("Nothing is sent when it cannot work anyway")
    func refusesEarly() async {
        let later = Date(timeIntervalSince1970: 1_900_000_000)
        await agent.set(quota: .exhausted(.fiveHour, resetsAt: later))
        #expect(await run().last == .stuck(at: .quota, .exhausted(until: later)))
        await agent.set(quota: .unreadable("x"))
        #expect(await run().last == .stuck(at: .quota, .quotaUnreadable))
        await agent.set(quota: .available)
        await agent.set(turns: [.turn(id: "old", .running)])
        #expect(await run().last == .stuck(at: .send, .busy))
        await agent.set(turns: [.turn(id: "old", .stopped)])
        #expect(await run().last == .stuck(at: .send, .interrupted))
        await agent.set(turns: [.unreadable("x")])
        #expect(await run().last == .stuck(at: .send, .conversationUnreadable))
        await agent.set(turns: [.turn(id: "old", .completed)])
        await agent.set(waiting: .unreadable("x"))
        #expect(await run().last == .stuck(at: .send, .conversationUnreadable))
        #expect(await agent.calls.isEmpty)
    }

    @Test("Nothing is sent when too much time has gone by with the questions, or while the command was being looked for", arguments: [
        // Every look at the clock takes four seconds.
        (10, false), (18, true),
    ] as [(TimeInterval, Bool)])
    func tooLateToSend(limit: TimeInterval, isWrittenDown: Bool) async {
        var test = ConnectionTest()
        test.limit = limit
        test.now = { [notes] in notes.now() }
        let count = Notes()
        let end = await test.run("hello", in: "c1", through: agent, writeDown: { count.add(.at(.send)); return true }) { _ in }
        #expect(end == .stuck(at: .send, .tooSlow))
        #expect(count.all.isEmpty == !isWrittenDown)
        #expect(await agent.calls.isEmpty)
    }

    @Test("When the time is up there is a result, even with a command that hangs. What becomes of it is told afterwards")
    func hangs() async {
        let notes = notes
        let gaveUp = ConnectionTest.Progress.stuck(at: .send, .notStarted(isTakenBack: false))
        await agent.whenSending {
            for _ in 0..<2000 where !notes.all.contains(gaveUp) { try? await Task.sleep(for: .milliseconds(5)) }
        }
        await agent.set(turns: [.turn(id: "old", .completed), .turn(id: "new", .completed)])
        var test = ConnectionTest()
        (test.limit, test.interval) = (0.05, .milliseconds(1))
        let start = Date()
        // The clock stands still, so only the real time is up.
        test.now = { start }
        await test.run("hello", in: "c1", through: agent) { notes.add($0) }
        #expect(notes.all == [.at(.quota), .at(.send), gaveUp, .at(.start), .at(.answer), .passed(after: 0)])
    }

    @Test("A command that was cut short: its message can still turn up, so do not say that nothing was sent", arguments: [
        (.gone, false), (.failed("x"), false), (.withdrawn, true),
    ] as [(WithdrawResult, Bool)])
    func cutShort(withdraw: WithdrawResult, isTakenBack: Bool) async {
        await agent.set(send: .unclear("cut short"), isInQueue: false)
        await agent.set(withdraw: withdraw)
        // Not even with a new turn, which can be the user's.
        await agent.set(turns: [.turn(id: "old", .completed), .turn(id: "new", .completed)])
        #expect(await run().last == .stuck(at: .send, .notStarted(isTakenBack: isTakenBack)))
        #expect(await agent.calls == ["send c1 hello", "withdraw c1 ?"])
    }

    @Test("A command that failed may have sent it all the same", arguments: [
        // Not in the queue, and nothing new in the conversation, twice.
        (.gone, [.turn(id: "old", .completed)], .stuck(at: .send, .notSent)),
        // Nobody can tell, so do not say that nothing was sent.
        (.gone, [.turn(id: "old", .completed), .unreadable("x")], .stuck(at: .send, .notStarted(isTakenBack: false))),
        (.gone, [.turn(id: "old", .completed), .turn(id: "old", .completed), .unreadable("x")], .stuck(at: .send, .notStarted(isTakenBack: false))),
        (.failed("no answer"), [.turn(id: "old", .completed)], .stuck(at: .send, .notStarted(isTakenBack: false))),
        // It turned up while taking it back.
        (.withdrawn, [.turn(id: "old", .completed)], .stuck(at: .send, .notStarted(isTakenBack: true))),
        // Taken already.
        (.gone, [.turn(id: "old", .completed), .turn(id: "old", .completed), .turn(id: "new", .failed)], .stuck(at: .answer, .failed)),
    ] as [(WithdrawResult, [LastTurn], ConnectionTest.Progress)])
    func failedCommand(withdraw: WithdrawResult, turns: [LastTurn], expected: ConnectionTest.Progress) async {
        await agent.set(send: .failed("exit 101"), isInQueue: false)
        await agent.set(withdraw: withdraw)
        await agent.set(turns: turns)
        #expect(await run().last == expected)
        #expect(await agent.calls == ["send c1 hello", "withdraw c1 ?"])
    }

    @Test("A command that never ran, and one that was cut short but got through")
    func otherCommands() async {
        await agent.set(send: .notStarted("x"))
        #expect(await run().last == .stuck(at: .send, .notSent))
        await agent.set(send: .unclear("cut short"))
        await agent.set(turns: [.turn(id: "old", .completed), .turn(id: "new", .completed)])
        guard case .passed = await run().last else { Issue.record("did not pass"); return }
    }

    @Test("Nobody picks it up: wakes the app twice, then takes the message back within three minutes", arguments: [
        (.withdrawn, true), (.failed("x"), false), (.gone, false),
    ] as [(WithdrawResult, Bool)])
    func notStarted(result: WithdrawResult, isTakenBack: Bool) async {
        await agent.set(withdraw: result)
        let began = notes.now()
        #expect(await run().last == .stuck(at: .start, .notStarted(isTakenBack: isTakenBack)))
        #expect(notes.now().timeIntervalSince(began) < 190)
        #expect(await agent.calls == ["send c1 hello", "wake quietly", "wake", "withdraw c1 q1"])
    }

    @Test("Taken in the last moment still counts")
    func lastMoment() async {
        await agent.set(withdraw: .gone)
        let looks = 1 + 200
        await agent.set(turns: Array(repeating: .turn(id: "old", .completed), count: looks) + [.turn(id: "new", .completed)])
        // Far more looks than fit into the time, so only the last one after taking back can find it.
        #expect(await run().last == .stuck(at: .start, .notStarted(isTakenBack: false)))
    }

    @Test("What can become of the turn", arguments: [
        (.turn(id: "new", .failed), .stuck(at: .answer, .failed)), (.turn(id: "new", .stopped), .stuck(at: .answer, .stoppedByUser)),
        (.turn(id: "new", .running), .stuck(at: .answer, .tooSlow)),
    ] as [(LastTurn, ConnectionTest.Progress)])
    func turns(end: LastTurn, expected: ConnectionTest.Progress) async {
        await agent.set(turns: [.turn(id: "old", .completed), .turn(id: "new", .running), end])
        #expect(await run().last == expected)
    }

    @Test("One line for the log")
    func description() {
        #expect("\(ConnectionTest.Progress.at(.send))" == "at send")
        #expect("\(ConnectionTest.Progress.passed(after: 8.4))" == "passed after 8 s")
        #expect("\(ConnectionTest.Progress.stuck(at: .start, .notStarted(isTakenBack: true)))" == "stuck at start: notStarted(isTakenBack: true)")
    }

    @Test("Cancelled before anything is sent: no note is made either, or quitting would warn about a message that never was")
    func cancelledEarly() async {
        var test = ConnectionTest()
        test.now = { [notes] in notes.now() }
        let end = await test.run(
            "hello", in: "c1", through: agent, isWanted: { false }, writeDown: { Issue.record("wrote a note"); return true }
        ) { _ in }
        #expect(end == .stuck(at: .send, .cancelled))
        #expect(await agent.calls.isEmpty)
    }

    @Test("Cancelled in the last moment, while the app looks around once more: still nothing is sent")
    func cancelledLate() async {
        let hasLookedAround = Notes()
        let end = await ConnectionTest().run("hello", in: "c1", through: agent, isWanted: { hasLookedAround.all.isEmpty }, mayGoOut: {
            hasLookedAround.add(.at(.send))
            return true
        }) { _ in }
        #expect(end == .stuck(at: .send, .cancelled))
        #expect(await agent.calls.isEmpty)
    }

    @Test("Cancelled: taken back while it is still in the queue")
    func cancelled() async {
        let notes = notes
        #expect(await run(isWanted: { !notes.all.contains(.at(.start)) }).last == .stuck(at: .start, .cancelled))
        #expect(await agent.calls == ["send c1 hello", "withdraw c1 q1"])
    }
}
