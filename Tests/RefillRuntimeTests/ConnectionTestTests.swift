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
    /// One per look, the last one for ever.
    var turns: [LastTurn] = [.turn(id: "old", .completed)]
    private(set) var calls: [String] = []

    init(_ change: (isolated PlayedAgent) -> Void = { _ in }) async { change(self) }

    func set(quota: QuotaAnswer) { quotaAnswer = quota }
    func set(send: SendResult, isInQueue: Bool = true) { (sendResult, self.isInQueue) = (send, isInQueue) }
    func set(withdraw: WithdrawResult) { withdrawResult = withdraw }
    func set(turns: [LastTurn]) { self.turns = turns }

    func quota() async -> QuotaAnswer { quotaAnswer }
    func movedOn(_: String, from _: String, since _: Date) async -> MovedOnAnswer { .no }

    func send(_ text: String, to conversation: String, ifWanted: @Sendable () async -> Bool) async -> SendResult {
        guard await ifWanted() else { return .notStarted("no longer wanted") }
        calls.append("send \(conversation) \(text)")
        return sendResult
    }

    func findQueued(in _: String) async -> QueueAnswer { isInQueue ? .found(item: "q1") : .missing }

    func withdraw(_ item: String?, from conversation: String) async -> WithdrawResult {
        calls.append("withdraw \(conversation) \(item ?? "?")")
        return withdrawResult
    }

    func wake(_ conversation: String, quietly: Bool) async { calls.append(quietly ? "wake quietly" : "wake") }
    func idleConversations() async -> [Conversation] { [] }
    func lastTurn(of _: String) async -> LastTurn { turns.count > 1 ? turns.removeFirst() : turns[0] }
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

    private func run(isWanted: @escaping @Sendable () async -> Bool = { true }) async -> [ConnectionTest.Progress] {
        var test = ConnectionTest()
        test.interval = .milliseconds(1)
        test.now = { [notes] in notes.now() }
        await test.run("hello", in: "c1", through: agent, isWanted: isWanted) { [notes] in notes.add($0) }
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
        await agent.set(turns: [.unreadable("x")])
        #expect(await run().last == .stuck(at: .send, .conversationUnreadable))
        #expect(await agent.calls.isEmpty)
    }

    @Test("A command that failed may have sent it all the same")
    func failedCommand() async {
        await agent.set(send: .notStarted("x"))
        #expect(await run().last == .stuck(at: .send, .notSent))
        await agent.set(send: .failed("exit 101"), isInQueue: false)
        #expect(await run().last == .stuck(at: .send, .notSent))
        #expect(await agent.calls.last == "withdraw c1 ?")
        // Nobody can tell, so do not say that nothing was sent.
        await agent.set(withdraw: .failed("no answer"))
        #expect(await run().last == .stuck(at: .send, .notStarted(isTakenBack: false)))
        await agent.set(withdraw: .gone)
        await agent.set(send: .unclear("cut short"), isInQueue: true)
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

    @Test("Cancelled: taken back while it is still in the queue")
    func cancelled() async {
        let notes = notes
        #expect(await run(isWanted: { !notes.all.contains(.at(.start)) }).last == .stuck(at: .start, .cancelled))
        #expect(await agent.calls == ["send c1 hello", "withdraw c1 q1"])
    }
}
