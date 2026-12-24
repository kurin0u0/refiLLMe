import Foundation
import RefillCore
import Testing
@testable import RefillRuntime

/// Answers like a Codex that works, unless told otherwise, and remembers what it was asked.
private actor FakeAgent: AgentConnector {
    nonisolated let agent = Agent.codex
    nonisolated let events: AsyncStream<Event>
    nonisolated let report: AsyncStream<Event>.Continuation

    private(set) var calls: [String] = []
    private var sendResult = SendResult.queued(item: "q1")
    private var withdrawResult = WithdrawResult.withdrawn
    private var newest = LastTurn.none
    private var newTurn = MovedOnAnswer.no
    private var onSend: @Sendable () -> Void = {}
    private var beforeSending: @Sendable () async -> Void = {}

    init(isCaughtUp: Bool = true) {
        (events, report) = AsyncStream.makeStream()
        if isCaughtUp { report.yield(.caughtUp(.codex)) }
    }

    func answer(sendWith result: SendResult) { sendResult = result }
    func answer(withdrawWith result: WithdrawResult) { withdrawResult = result }
    func answer(lastTurnWith turn: LastTurn) { newest = turn }
    func answer(movedOnWith answer: MovedOnAnswer) { newTurn = answer }
    func whenSending(_ action: @escaping @Sendable () -> Void) { onSend = action }
    /// While looking for the command, for example.
    func whenPreparing(_ action: @escaping @Sendable () async -> Void) { beforeSending = action }

    func quota() async -> QuotaAnswer {
        calls.append("quota")
        return .available
    }

    func movedOn(_ conversation: String, from turn: String, since: Date) async -> MovedOnAnswer {
        calls.append("movedOn \(conversation) \(turn)")
        return newTurn
    }

    func send(
        _ text: String, to conversation: String, ifWanted: @Sendable () async -> Bool
    ) async -> SendResult {
        await beforeSending()
        guard await ifWanted() else { return .notStarted("no longer wanted") }
        calls.append("send \(conversation) \(text)")
        onSend()
        return sendResult
    }

    func findQueued(in conversation: String) async -> QueueAnswer {
        calls.append("find \(conversation)")
        return .missing
    }

    func withdraw(_ item: String?, from conversation: String) async -> WithdrawResult {
        calls.append("withdraw \(conversation) \(item ?? "?")")
        return withdrawResult
    }

    func wake(_ conversation: String, quietly: Bool) async {
        calls.append("wake \(conversation) \(quietly)")
    }

    func idleConversations() async -> [Conversation] { [] }
    func lastTurn(of conversation: String) async -> LastTurn { newest }
}

private final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@Suite struct RunnerTests {
    private let folder: TemporaryFolder
    private let store: Store
    private let agent = FakeAgent()
    private let notices = Box<[Notice.Kind]>([])
    private let surroundings = Box(Surroundings())

    init() throws {
        folder = try TemporaryFolder()
        store = try Store(folder: folder.url)
        var settings = Settings()
        settings.setUpAt = Date() - 3600
        try store.save(settings)
    }

    private func runner(now: @escaping @Sendable () -> Date = { Date() }) throws -> Runner {
        let (notices, surroundings) = (notices, surroundings)
        return Runner(
            contents: try store.load(now: Date()), store: store, connectors: [agent],
            hooks: .init(
                now: now, surroundings: { surroundings.value }, message: { _ in "go on" }, notify: { notices.value.append($0.kind) }
            )
        )
    }

    /// Stopped a while ago and already past its reset.
    private func stop(_ turn: String = "t1", resetsIn seconds: TimeInterval = -120) -> QuotaStop {
        QuotaStop(
            id: StopID(agent: .codex, turn: turn), conversation: "c1", title: "Title", stoppedAt: Date() - 600,
            window: .fiveHour, resetsAt: Date() + seconds, access: .limited
        )
    }

    private func wait(_ limit: Duration = .seconds(60), until condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test("Asks, checks and sends, with the record on disk before the command runs")
    func savesBeforeSending() async throws {
        let runner = try runner()
        let onDisk = Box<Phase?>(nil)
        let store = store
        await agent.whenSending { onDisk.value = try? store.load(now: Date()).state.records.first?.phase }
        await runner.start()
        agent.report.yield(.stopped(stop()))
        #expect(await wait { await runner.snapshot.state.records.first?.phase == .queued })
        #expect(await agent.calls == ["quota", "movedOn c1 t1", "send c1 go on"])
        #expect(onDisk.value == .sending)

        agent.report.yield(.turnStarted(.codex, conversation: "c1", NewTurn(id: "t2", startedAt: Date(), starter: .queue)))
        #expect(await wait { await runner.snapshot.state.records.first?.outcome == .continued })
        #expect(notices.value == [.waiting, .continued])
        #expect(try store.load(now: Date()).state.records.first?.outcome == .continued)
    }

    @Test("9.5: nobody says that the lid was closed, and still nothing is sent")
    func closedLid() async throws {
        let runner = try runner()
        await runner.start()
        surroundings.value = Surroundings(isOnPower: false, isLidClosed: true)
        agent.report.yield(.stopped(stop()))
        #expect(await wait { await runner.snapshot.holds[.codex] == .lidClosed })
        #expect(await agent.calls.isEmpty)
        #expect(await runner.snapshot.isOnPower == false)

        surroundings.value = Surroundings(isLidClosed: true)
        await runner.handle(.tick)
        #expect(await wait { await runner.snapshot.state.records.first?.phase == .queued })
    }

    @Test("Sends nothing when the list cannot be saved")
    func doesNotSendUnsaved() async throws {
        let runner = try runner()
        await runner.start()
        // A folder in place of the file makes every save fail, also for root.
        try FileManager.default.createDirectory(
            at: folder.url.appendingPathComponent("state.json/x"), withIntermediateDirectories: true
        )
        agent.report.yield(.stopped(stop()))
        #expect(await wait { await runner.snapshot.state.records.first?.attempts == 1 })
        #expect(await agent.calls == ["quota", "movedOn c1 t1"])
    }

    @Test("What could not be saved is saved as soon as the disk allows it")
    func savesLater() async throws {
        let runner = try runner()
        await runner.start()
        agent.report.yield(.stopped(stop(resetsIn: 3600)))
        #expect(await wait { await runner.snapshot.state.records.count == 1 })
        let file = folder.url.appendingPathComponent("state.json")
        let kept = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file.appendingPathComponent("x"), withIntermediateDirectories: true)

        await runner.handle(.skip(StopID(agent: .codex, turn: "t1")))
        #expect(await !runner.snapshot.isSaved)
        #expect(await runner.prepareToQuit(within: .seconds(1)) == .unsavedList)

        try FileManager.default.removeItem(at: file)
        try kept.write(to: file)
        #expect(await wait { await runner.snapshot.isSaved })
        #expect(try store.load(now: Date()).state.records.first?.outcome == .skipped)
    }

    @Test("Nothing goes out once it is no longer wanted, even in the last moment", arguments: [Event.setPaused(true), .skip(StopID(agent: .codex, turn: "t1"))])
    func changesItsMind(event: Event) async throws {
        let runner = try runner()
        await agent.whenPreparing { await runner.handle(event) }
        await runner.start()
        agent.report.yield(.stopped(stop()))
        #expect(await wait {
            guard await agent.calls.count == 2, let record = await runner.snapshot.state.records.first else { return false }
            // Skipped, or waiting for the end of the pause.
            return record.phase == .done || (record.phase == .waiting && record.cancellation == nil)
        })
        try await Task.sleep(for: .milliseconds(50))
        #expect(await agent.calls == ["quota", "movedOn c1 t1"])
    }

    @Test("9.1: the network is gone right before the command runs, so it goes out later")
    func goesOffline() async throws {
        let runner = try runner()
        let surroundings = surroundings
        await agent.whenPreparing { surroundings.value = Surroundings(isOnline: false) }
        await runner.start()
        agent.report.yield(.stopped(stop()))
        #expect(await wait { await runner.snapshot.holds[.codex] == .offline })
        #expect(await agent.calls == ["quota", "movedOn c1 t1"])
        #expect(await runner.snapshot.state.records.first?.phase == .waiting)
        #expect(await runner.snapshot.state.records.first?.attempts == 0)

        await agent.whenPreparing {}
        surroundings.value = Surroundings()
        await runner.handle(.tick)
        #expect(await wait { await runner.snapshot.state.records.first?.phase == .queued })
    }

    @Test("Does nothing before the agent has told what happened in the meantime")
    func waitsForNews() async throws {
        let first = try runner()
        await first.start()
        await first.handle(.stopped(stop(resetsIn: 3600)))
        await first.stop()
        var state = try store.load(now: Date()).state
        state.records[0].due = Date() - 60
        try store.save(state)

        let late = FakeAgent(isCaughtUp: false)
        let second = Runner(contents: try store.load(now: Date()), store: store, connectors: [late], hooks: .init(message: { _ in "go on" }))
        await second.start()
        // The conversation went on while the app was closed.
        late.report.yield(.turnStarted(.codex, conversation: "c1", NewTurn(id: "t2", startedAt: Date(), starter: .user)))
        late.report.yield(.caughtUp(.codex))
        #expect(await wait { await second.snapshot.state.records.first?.outcome == .continuedByUser })
        #expect(await late.calls.isEmpty)
    }

    @Test("Acts by itself when the time comes")
    func timerFires() async throws {
        let runner = try runner()
        await runner.start()
        let due = Date() + 0.5
        agent.report.yield(.stopped(stop(resetsIn: -59.5)))
        #expect(await wait { await agent.calls.contains("send c1 go on") })
        #expect(Date() >= due)
    }

    @Test("Takes a queued message back before quitting")
    func quitsCleanly() async throws {
        let runner = try runner()
        await runner.start()
        agent.report.yield(.stopped(stop()))
        #expect(await wait { await runner.snapshot.state.records.first?.phase == .queued })
        #expect(await runner.prepareToQuit(within: .seconds(5)) == nil)
        #expect(await agent.calls.last == "withdraw c1 q1")
        #expect(try store.load(now: Date()).state.records.first?.phase == .waiting)
    }

    @Test("7.5: says so when a message stays behind, and goes on when the user stays")
    func quitsWithLeftover() async throws {
        let runner = try runner()
        await agent.answer(withdrawWith: .failed("no such method"))
        await runner.start()
        agent.report.yield(.stopped(stop()))
        #expect(await wait { await runner.snapshot.state.records.first?.phase == .queued })
        #expect(await runner.prepareToQuit(within: .seconds(5)) == .message)

        // Taken back in a second attempt, so it has to be sent again.
        await agent.answer(withdrawWith: .withdrawn)
        #expect(await runner.prepareToQuit(within: .seconds(5)) == nil)
        await runner.handle(.setQuitting(false))
        #expect(await wait { await agent.calls.count { $0.hasPrefix("send") } == 2 })
    }

    @Test("Goes on with the saved list after a restart")
    func restarts() async throws {
        let first = try runner()
        await first.start()
        await first.handle(.stopped(stop(resetsIn: 3600)))
        await first.stop()

        let second = try runner()
        let record = await second.snapshot.state.records.first
        #expect(record?.phase == .waiting)
        #expect(record?.stop.title == "Title")
    }

    @Test("R5: a message that was being taken back when the app went down is taken back now, also with another tool at work")
    func finishesTakingBack() async throws {
        var state = State()
        var record = Record(stop: stop(), phase: .withdrawing, since: Date() - 3600, due: Date() - 3000)
        record.queueItem = "q1"
        record.cancellation = .skipped
        state.records = [record]
        try store.save(state)

        let runner = try runner()
        surroundings.value = Surroundings(isOnline: false)
        await runner.start(with: [.codex: .otherTool("Other")])
        #expect(await wait { await runner.snapshot.state.records.first?.outcome == .skipped })
        #expect(await agent.calls == ["withdraw c1 q1"])
    }

    // MARK: - Next to the connection test

    /// With a step every few milliseconds.
    private static func test(_ runner: Runner, isWanted: Box<Bool> = Box(true)) async -> [ConnectionTest.Progress] {
        let progress = Box<[ConnectionTest.Progress]>([])
        var test = ConnectionTest()
        test.interval = .milliseconds(5)
        await runner.test("hello", in: "c1", of: .codex, with: test, isWanted: { isWanted.value }) { progress.value.append($0) }
        return progress.value
    }

    @Test("10.1: the test leaves a conversation alone that is in the list")
    func testInList() async throws {
        let runner = try runner()
        await runner.start()
        await runner.handle(.stopped(stop(resetsIn: 3600)))
        #expect(await Self.test(runner) == [.stuck(at: .quota, .inList)])
        #expect(await agent.calls.isEmpty)
    }

    @Test("10.1: what stops during a test is not continued before the test is over")
    func stopsDuringTest() async throws {
        let runner = try runner()
        await runner.start()
        #expect(await wait { await agent.calls.isEmpty })
        async let progress = Self.test(runner)
        #expect(await wait { await agent.calls.contains("send c1 hello") })
        await runner.handle(.stopped(stop()))
        await runner.handle(.tick)
        #expect(await Self.test(runner) == [.stuck(at: .quota, .inList)])
        try await Task.sleep(for: .milliseconds(50))
        #expect(await agent.calls == ["quota", "find c1", "send c1 hello"])
        // Read from the log a little later, so that the record is still there when the test ends.
        await agent.answer(lastTurnWith: .turn(id: "test", .completed))
        guard case .passed = await progress.last else { Issue.record("did not pass"); return }
        #expect(await wait { await agent.calls.contains("movedOn c1 t1") })
    }

    @Test("2.3: the test sends nothing either once another tool has turned up, while the Mac sleeps, or while the app quits", arguments: [
        Event.blocked(.codex, .otherTool("Codex Reset")), .blocked(.codex, .unchecked), .tick, .setQuitting(true),
    ])
    func obstacleDuringTest(event: Event) async throws {
        let runner = try runner()
        await runner.start()
        await agent.whenPreparing { [surroundings] in
            if event == .tick { surroundings.value.isOnline = false }
            await runner.handle(event)
        }
        #expect(await Self.test(runner).last == .stuck(at: .send, .notSent))
        #expect(await !agent.calls.contains { $0.hasPrefix("send") })
        #expect(await runner.snapshot.state.tests.isEmpty)
    }

    @Test("10.1: the user can still run the test during a pause")
    func testDuringPause() async throws {
        let runner = try runner()
        await runner.start()
        await runner.handle(.setPaused(true))
        async let progress = Self.test(runner)
        #expect(await wait { await agent.calls.contains("send c1 hello") })
        await agent.answer(lastTurnWith: .turn(id: "test", .completed))
        guard case .passed = await progress.last else { Issue.record("did not pass"); return }
    }

    /// Cancelled when its message is already out, and Codex does not answer when it should give it back.
    private func leaveMessageOfTest(in runner: Runner) async {
        await agent.answer(withdrawWith: .failed("no answer"))
        let isWanted = Box(true)
        await agent.whenSending { isWanted.value = false }
        #expect(await Self.test(runner, isWanted: isWanted).last == .stuck(at: .start, .notStarted(isTakenBack: false)))
    }

    @Test("9.1: the test is written down before its message goes out")
    func writesTestDown() async throws {
        let runner = try runner()
        await runner.start()
        let (isOnDisk, store) = (Box(false), store)
        await agent.whenSending { isOnDisk.value = (try? store.load(now: Date()).state.tests["c1"]?.agent) == .codex }
        await agent.answer(lastTurnWith: .turn(id: "before", .completed))
        async let progress = Self.test(runner)
        #expect(await wait { await agent.calls.contains("send c1 hello") })
        #expect(isOnDisk.value)
        await agent.answer(lastTurnWith: .turn(id: "test", .completed))
        guard case .passed = await progress.last else { Issue.record("did not pass"); return }
        #expect(try store.load(now: Date()).state.tests.isEmpty)
    }

    @Test("9.1: a test that cannot be written down sends nothing, and leaves nothing to take back")
    func testNotWrittenDown() async throws {
        let runner = try runner()
        await runner.start()
        try FileManager.default.createDirectory(
            at: folder.url.appendingPathComponent("state.json/x"), withIntermediateDirectories: true
        )
        #expect(await Self.test(runner).last == .stuck(at: .send, .notSaved))
        #expect(await runner.snapshot.state.tests.isEmpty)
        #expect(await agent.calls.contains { $0.hasPrefix("send") } == false)
        #expect(await runner.prepareToQuit(within: .seconds(5)) == nil)
    }

    @Test("9.1: what a test could not take back goes first, also after a restart", arguments: [WithdrawResult.withdrawn, .gone])
    func leftFromTest(result: WithdrawResult) async throws {
        var timing = Timing()
        timing.answerLimit = 2
        timing.askAgain = 0.1
        let first = try runner()
        await first.start()
        await leaveMessageOfTest(in: first)
        await first.stop()

        let later = FakeAgent()
        await later.answer(withdrawWith: .failed("no answer"))
        let second = Runner(
            contents: try store.load(now: Date()), store: store, connectors: [later], hooks: .init(message: { _ in "go on" }), timing: timing
        )
        await second.start()
        await second.handle(.stopped(stop()))
        #expect(await wait { await second.snapshot.state.records.first?.failedAsks ?? 0 > 1 })
        #expect(await Set(later.calls) == ["quota", "withdraw c1 ?"])

        await later.answer(withdrawWith: result)
        #expect(await wait { await later.calls.last == "send c1 go on" })
        // Codex may have taken it a moment ago. Then its turn gets some time to show up.
        let end = result == .gone ? ["withdraw c1 ?", "quota", "movedOn c1 t1", "send c1 go on"] : ["withdraw c1 ?", "movedOn c1 t1", "send c1 go on"]
        #expect(await later.calls.suffix(end.count) == end)
        #expect(try store.load(now: Date()).state.tests.isEmpty)
    }

    @Test("9.1: the note stays for as long as nobody can tell what has become of the message", arguments: [
        (.unclear("cut short"), .notStarted(isTakenBack: false)), (.failed("exit 1"), .notSent),
    ] as [(SendResult, ConnectionTest.Trouble)])
    func keepsNote(result: SendResult, trouble: ConnectionTest.Trouble) async throws {
        let runner = try runner()
        await runner.start()
        await agent.answer(sendWith: result)
        await agent.answer(withdrawWith: .gone)
        #expect(await Self.test(runner).last == .stuck(at: .send, trouble))
        #expect(try store.load(now: Date()).state.tests.isEmpty == (trouble == .notSent))
    }

    @Test("9.1: no second test while the message of the first one can still turn up, also after quitting")
    func testAgain() async throws {
        let first = try runner()
        await first.start()
        await agent.answer(sendWith: .unclear("cut short"))
        await agent.answer(withdrawWith: .gone)
        let unclear = ConnectionTest.Progress.stuck(at: .send, .notStarted(isTakenBack: false))
        #expect(await Self.test(first).last == unclear)
        let note = try #require(try store.load(now: Date()).state.tests["c1"])
        #expect(await Self.test(first).last == .stuck(at: .send, .unsettled))
        #expect(await first.prepareToQuit(within: .seconds(5)) == .message)
        await first.stop()

        let clock = Box(note.sentAt + 179)
        let second = try runner { clock.value }
        await second.start()
        #expect(await Self.test(second).last == .stuck(at: .send, .unsettled))
        #expect(await second.snapshot.state.tests == ["c1": note])
        #expect(await agent.calls.count { $0.hasPrefix("send") } == 1)

        clock.value += 1
        #expect(await Self.test(second).last == unclear)
        #expect(await agent.calls.count { $0.hasPrefix("send") } == 2)
        #expect(await second.snapshot.state.tests["c1"]?.sentAt == clock.value)
    }

    @Test("9.1: nothing is sent when Codex takes the message of the test at the last moment")
    func testRunsAfterAll() async throws {
        var state = State()
        state.tests = ["c1": TestMessage(agent: .codex, sentAt: Date() - 3600)]
        try store.save(state)
        var timing = Timing()
        timing.askAgain = 0.1
        let runner = Runner(
            contents: try store.load(now: Date()), store: store, connectors: [agent], hooks: .init(message: { _ in "go on" }), timing: timing
        )
        await agent.answer(withdrawWith: .gone)
        await agent.answer(movedOnWith: .yes(NewTurn(id: "test", startedAt: Date(), starter: .queue)))
        await runner.start()
        await runner.handle(.stopped(stop()))
        #expect(await wait { await runner.snapshot.state.records.first?.outcome == .continuedByUser })
        #expect(await agent.calls == ["quota", "withdraw c1 ?", "quota", "movedOn c1 t1"])
    }

    @Test("7.5: what a test has left is taken back before quitting, also after a restart", arguments: [
        // When it is not in the queue, it may not be there yet.
        (.withdrawn, 0), (.gone, 180),
    ] as [(WithdrawResult, TimeInterval)])
    func quitsAfterTest(result: WithdrawResult, seconds: TimeInterval) async throws {
        let first = try runner()
        await first.start()
        await leaveMessageOfTest(in: first)
        #expect(await first.prepareToQuit(within: .seconds(5)) == .message)
        await first.stop()

        let clock = Box(Date())
        let second = try runner { clock.value }
        await second.start()
        #expect(await second.prepareToQuit(within: .seconds(5)) == .message)
        await agent.answer(withdrawWith: result)
        #expect(await second.prepareToQuit(within: .seconds(5)) == (seconds == 0 ? nil : .message))
        clock.value += seconds
        #expect(await second.prepareToQuit(within: .seconds(5)) == nil)
        #expect(try store.load(now: Date()).state.tests.isEmpty)
    }

    @Test("7.5: quitting waits for a test that takes its message back")
    func quitsDuringTest() async throws {
        let runner = try runner()
        await runner.start()
        let isWanted = Box(true)
        async let progress = Self.test(runner, isWanted: isWanted)
        #expect(await wait { await agent.calls.contains("send c1 hello") })
        isWanted.value = false
        #expect(await runner.prepareToQuit(within: .seconds(5)) == nil)
        #expect(await agent.calls.count { $0.hasPrefix("withdraw") } == 1)
        #expect(await progress.last == .stuck(at: .start, .cancelled))
    }

    @Test("Tells the interface only when something changed")
    func reportsChanges() async throws {
        let count = Box(0)
        let runner = Runner(
            contents: try store.load(now: Date()), store: store, connectors: [agent],
            hooks: .init(message: { _ in "" }, changed: { _ in count.value += 1 })
        )
        await runner.start()
        #expect(count.value == 1)
        await runner.handle(.tick)
        await runner.handle(.tick)
        #expect(count.value == 1)
        await runner.handle(.setPaused(true))
        #expect(count.value == 2)
    }
}
