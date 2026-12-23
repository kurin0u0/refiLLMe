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
    private var onSend: @Sendable () -> Void = {}

    init() {
        (events, report) = AsyncStream.makeStream()
    }

    func answer(sendWith result: SendResult) { sendResult = result }
    func whenSending(_ action: @escaping @Sendable () -> Void) { onSend = action }

    func quota() async -> QuotaAnswer {
        calls.append("quota")
        return .available
    }

    func movedOn(_ conversation: String, from turn: String, since: Date) async -> MovedOnAnswer {
        calls.append("movedOn \(conversation) \(turn)")
        return .no
    }

    func send(_ text: String, to conversation: String) async -> SendResult {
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
        return .withdrawn
    }

    func wake(_ conversation: String, quietly: Bool) async {
        calls.append("wake \(conversation) \(quietly)")
    }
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

    init() throws {
        folder = try TemporaryFolder()
        store = try Store(folder: folder.url)
        var settings = Settings()
        settings.firstLaunch = Date() - 3600
        try store.save(settings)
    }

    private func runner() throws -> Runner {
        let notices = notices
        return Runner(
            contents: try store.load(now: Date()), store: store, connectors: [agent],
            hooks: .init(message: { _ in "go on" }, notify: { notices.value.append($0.kind) })
        )
    }

    /// Stopped a while ago and already past its reset.
    private func stop(_ turn: String = "t1", resetsIn seconds: TimeInterval = -120) -> QuotaStop {
        QuotaStop(
            id: StopID(agent: .codex, turn: turn), conversation: "c1", title: "Title", stoppedAt: Date() - 600,
            window: .fiveHour, resetsAt: Date() + seconds, access: .limited
        )
    }

    private func wait(_ limit: Duration = .seconds(5), until condition: () async -> Bool) async -> Bool {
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

    @Test("Acts by itself when the time comes")
    func timerFires() async throws {
        let runner = try runner()
        await runner.start()
        agent.report.yield(.stopped(stop(resetsIn: -59.5)))
        #expect(await wait { await runner.snapshot.state.records.first != nil })
        #expect(await agent.calls.isEmpty)
        #expect(await wait { await agent.calls.contains("send c1 go on") })
    }

    @Test("Takes a queued message back before quitting")
    func quitsCleanly() async throws {
        let runner = try runner()
        await runner.start()
        agent.report.yield(.stopped(stop()))
        #expect(await wait { await runner.snapshot.state.records.first?.phase == .queued })
        #expect(await runner.prepareToQuit(within: .seconds(5)))
        #expect(await agent.calls.last == "withdraw c1 q1")
        #expect(try store.load(now: Date()).state.records.first?.phase == .waiting)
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
