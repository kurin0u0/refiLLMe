import Foundation
import RefillCore
import Testing
@testable import RefillRuntime

@Suite("10.4: the log")
struct EventLogTests {
    private let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    @Test("Old lines go once there are too many, and a new start goes on where the last one ended")
    func size() throws {
        let line = Array(repeating: "x", count: 40).joined(separator: " ")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for round in 0..<3 {
            let log = EventLog(folder: folder.url, limit: 1000)
            for number in 0..<10 { log.add("\(round)-\(number) \(line)", at: start) }
        }
        let lines = EventLog(folder: folder.url, limit: 1000).contents.split(separator: "\n")
        #expect(lines.last?.hasPrefix("2027-01-15T08:00:00Z 2-9 x x x") == true)
        #expect((9...18).contains(lines.count))
        let numbers = lines.map { $0.split(separator: " ")[1] }
        #expect(numbers == numbers.sorted())
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted()
        #expect(files == ["refillme.log", "refillme.old.log"])
    }

    @Test("Without a folder to write to, nothing happens")
    func noFolder() {
        let log = EventLog(folder: folder.url.appendingPathComponent("gone"))
        log.add("x")
        #expect(log.contents.isEmpty)
    }

    @Test("What comes from outside is cleaned", arguments: [
        ("failed to read /Users/example/My Garden/plan.md: gone", "failed to read ~/…: gone"),
        ("no \"/home/moss/work/x y/z\" here", "no \"~/…\" here"),
        ("cannot open /Users/example/.codex/auth.json", "cannot open ~/.codex/auth.json"),
        ("logged in as moss@example.com, or not", "logged in as …@… or not"),
        ("Bearer eyJhbGciOiJub25lIiwidHlwIjoiSldUIn0.eyJlbWFpbCI6Im1vc3NAZXhhbXBsZS5jb20i.x", "Bearer …ldUIn0.…5jb20i.x"),
        ("thread not loaded: 01a2a489-2371-7bb0-92bb-44eb1f2e2fc2", "thread not loaded: …2e2fc2"),
        ("one\n  two\tthree", "one two three"),
    ])
    func cleaned(text: String, expected: String) {
        let clean = LogText.clean(text, home: "/nonexistent")
        #expect(clean == expected)
        #expect(LogText.clean(clean, home: "/nonexistent") == clean)
    }

    @Test("The user's own folder goes wherever it is, and long messages are cut")
    func home() {
        #expect(LogText.clean("in /private/x/moss/garden", home: "/private/x/moss") == "in ~/…")
        let long = LogText.clean(String(repeating: "word ", count: 200))
        #expect(long.count == 501 && long.hasSuffix("…"))
    }

    @Test("Nothing gets in or out without being cleaned, whoever writes it")
    func alwaysCleans() {
        let log = EventLog(folder: folder.url)
        log.add("Codex 1.2.3 has changed: no thread 01a2a489-2371-7bb0-92bb-44eb1f2e2fc2 for moss@example.com")
        log.add("Codex 1.2.3 has changed: /Users/example/My Garden/plan.md")
        #expect(log.contents.contains("Codex 1.2.3 has changed: no thread …2e2fc2 for …@…\n"))
        #expect(log.contents.contains("Codex 1.2.3 has changed: ~/…\n"))

        let tool = OtherTool(name: "moss@example.com", exit: .menuBar)
        let report = log.report(about: "App", health: [.codex: AgentHealth(.ready(version: "1.2.3"), otherTools: [tool])], snapshot: .init())
        #expect(report.hasPrefix("App\n"))
        #expect(report.contains("codex: ready(version: \"1.2.3\"), next to …@…\n"))
        #expect(!report.contains("example"))
    }

    @Test("What an earlier version has let through does not get out either")
    func cleansOldLines() throws {
        let file = folder.url.appendingPathComponent("refillme.log")
        try Data("2027-01-15T08:00:00Z no plan.md in /Users/example/My Garden\n2027-01-15T08:00:01Z moss@example.com\n".utf8).write(to: file)
        #expect(EventLog(folder: folder.url).contents == "2027-01-15T08:00:00Z no plan.md in ~/…\n2027-01-15T08:00:01Z …@…\n")
    }

    @Test("A last line cut short in the older file stays a line of its own, and so does one that ends in CR LF")
    func keepsLinesApart() throws {
        try Data("2027-01-15T07:59:59Z moss@example.com".utf8).write(to: folder.url.appendingPathComponent("refillme.old.log"))
        // CR LF after a plain word: had it been left in the line, cleaning would turn it into a space at the end.
        try Data("2027-01-15T08:00:00Z no plan.md in /Users/example/My Garden\n2027-01-15T08:00:01Z launched\r\n2027-01-15T08:00:02Z stopped\n".utf8)
            .write(to: folder.url.appendingPathComponent("refillme.log"))
        #expect(EventLog(folder: folder.url).contents == """
            2027-01-15T07:59:59Z …@…
            2027-01-15T08:00:00Z no plan.md in ~/…
            2027-01-15T08:00:01Z launched
            2027-01-15T08:00:02Z stopped

            """)
    }

    @Test("A whole story, without a name")
    func story() async throws {
        let log = EventLog(folder: folder.url)
        let store = try Store(folder: folder.url)
        var contents = try store.load(now: Date())
        contents.settings.setUpAt = Date() - 3600
        let agent = StubbornAgent()
        let runner = Runner(contents: contents, store: store, connectors: [agent], hooks: .init(message: { _ in "secret words" }, log: { log.add($0) }))
        await runner.start()
        await runner.handle(.stopped(QuotaStop(
            id: StopID(agent: .codex, turn: "turn-000000-aaaaaa"), conversation: "conversation-bbbbbb", title: "secret garden", stoppedAt: Date() - 600,
            window: .fiveHour, resetsAt: Date() - 120, access: .limited
        )))
        await runner.handle(.turnStarted(.codex, conversation: "somebody-else-cccccc", NewTurn(id: "x", startedAt: Date(), starter: .user)))
        for _ in 0..<500 where !log.contents.contains("not started") { try await Task.sleep(for: .milliseconds(10)) }
        await runner.stop()

        let text = log.contents
        for part in [
            "Mac: online, on power, lid open", "launched", "codex stop …aaaaaa in …bbbbbb at ", "codex stop …aaaaaa: waiting", ": quota for codex stop …aaaaaa",
            ": available", "codex stop …aaaaaa: sending", "not started: no ~/…\n",
        ] { #expect(text.contains(part), "\(part) is not in\n\(text)") }
        for secret in ["secret", "garden", "example", "conversation-", "turn-0", "cccccc"] { #expect(!text.contains(secret), "\(secret) is in\n\(text)") }
    }
}

/// Never gets a message out, and says why with things nobody else should see.
private struct StubbornAgent: AgentConnector {
    let agent = Agent.codex
    let events = AsyncStream<Event> { $0.yield(.caughtUp(.codex)) }

    func quota() async -> QuotaAnswer { .available }
    func movedOn(_: String, from _: String, since _: Date) async -> MovedOnAnswer { .no }
    func send(_: String, to _: String, ifWanted _: @Sendable () async -> Bool) async -> SendResult {
        .notStarted("no /Users/example/secret garden for example")
    }

    func findQueued(in _: String) async -> QueueAnswer { .missing }
    func withdraw(_: String?, from _: String) async -> WithdrawResult { .gone }
    func wake(_: String, quietly _: Bool) async {}
    func idleConversations() async -> [Conversation] { [] }
    func lastTurn(of _: String) async -> LastTurn { .none }
}
