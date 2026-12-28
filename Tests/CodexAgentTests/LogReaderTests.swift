@testable import CodexAgent
import Foundation
import RefillCore
import Testing

private let start = FakeSessions.start
private let later = start + 3600

@Suite("One conversation")
struct OneConversationTests {
    /// The shape Codex writes for an ordinary sandbox, with the list of files and folders left empty.
    static let restricted = #"{"type":"managed","file_system":{"type":"restricted","entries":[]},"network":"restricted"}"#

    @Test("L1: only a turn that ended at the quota is a stop")
    func endings() throws {
        let endings: [(String, [String], Bool)] = [
            ("quota", L.stoppedTurn("t1", from: 10, to: 60), true),
            ("finished", [L.started("t1", at: 10), L.tokens(at: 50, used: 100), L.completed("t1", at: 60)], false),
            ("stopped by the user", [L.started("t1", at: 10), L.tokens(at: 50, used: 100), L.aborted("t1", at: 60)], false),
            ("network", [L.started("t1", at: 10), L.completed("t1", at: 60, error: #""stream_disconnected""#)], false),
            ("detailed error", [L.started("t1", at: 10), L.completed("t1", at: 60, error: #"{"http_connection_failed":{"http_status_code":429}}"#)], false),
            ("still running", [L.started("t1", at: 10), L.tokens(at: 50, used: 100)], false),
            ("continued by the user", L.stoppedTurn("t1", from: 10, to: 60) + [L.started("t2", at: 90)], false),
        ]
        for (name, lines, isStop) in endings {
            let fake = try FakeSessions()
            try fake.write("a", [L.meta("a")] + lines + [L.chatter(at: 100)])
            var reader = fake.reader()
            _ = reader.scan(now: later)
            #expect(reader.stops.count == (isStop ? 1 : 0), "\(name)")
        }
    }

    @Test("A stop has the turn, the time, the limit and the access")
    func details() throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a")] + L.stoppedTurn("t1", from: 10, to: 60))
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops == [LoggedStop(
            turn: "t1", conversation: "a", stoppedAt: start + 60,
            limit: .init(window: .fiveHour, resetsAt: start + 3 * 3600, isCertain: false),
            access: .limited, originIsKnown: true, folder: "/tmp/made-up/garden"
        )])
    }

    @Test("L2: figures come from the last line that has any")
    func emptyFigures() throws {
        let fake = try FakeSessions()
        try fake.write("a", [
            L.meta("a"), L.started("t1", at: 10), L.context("t1", at: 10), L.tokens(at: 40), L.chatter(at: 41),
            L.tokens(at: 50, limit: "premium"), L.outOfQuota("t1", at: 60),
        ])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.first?.limit == .init(window: .fiveHour, resetsAt: start + 3 * 3600, isCertain: false))
    }

    @Test("Figures can be from an earlier turn, or missing")
    func figuresFromEarlier() throws {
        let fake = try FakeSessions()
        let stopped = [L.started("t2", at: 100), L.context("t2", at: 100), L.outOfQuota("t2", at: 101)]
        try fake.write("a", [L.meta("a"), L.started("t1", at: 10), L.tokens(at: 40), L.completed("t1", at: 50)] + stopped)
        try fake.write("b", [L.meta("b")] + stopped.map { $0.replacingOccurrences(of: "t2", with: "t9") })
        var reader = fake.reader()
        _ = reader.scan(now: later)
        let limits = Dictionary(uniqueKeysWithValues: reader.stops.map { ($0.conversation, $0.limit?.resetsAt) })
        #expect(limits == ["a": start + 3 * 3600, "b": nil])
    }

    @Test("L3: which limit was hit", arguments: [
        // used, weekly used, expected
        (74.0, 30.0, QuotaWindow.fiveHour),
        (100.0, 60.0, .fiveHour),
        (100.0, 100.0, .weekly),
        (40.0, 100.0, .weekly),
        (91.0, 99.0, .weekly),
    ])
    func whichLimit(used: Double, weekly: Double, expected: QuotaWindow) throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a"), L.started("t1", at: 10), L.tokens(at: 40, used: used, weekly: weekly), L.outOfQuota("t1", at: 60)])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.first?.limit?.window == expected)
    }

    @Test("L4: a plan with only a weekly limit reports it first")
    func weeklyOnly() throws {
        let fake = try FakeSessions()
        let weekly = L.window(used: 100, minutes: 10080, resets: 2 * 3600)
        try fake.write("a", [L.meta("a"), L.started("t1", at: 10), L.tokens(at: 40, primary: weekly), L.outOfQuota("t1", at: 60)])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.first?.limit == .init(window: .weekly, resetsAt: start + 2 * 3600))
    }

    @Test("Without a length, more than five hours away counts as weekly")
    func unknownLength() throws {
        #expect(StopFinder.window(minutes: nil, resetsIn: 4 * 3600) == .fiveHour)
        #expect(StopFinder.window(minutes: nil, resetsIn: 6 * 3600) == .weekly)
        #expect(StopFinder.window(minutes: 300, resetsIn: 5 * 3600) == .fiveHour)
        #expect(StopFinder.window(minutes: 10080, resetsIn: 60) == .weekly)
    }

    @Test("Figures whose reset has already passed are old")
    func oldFigures() throws {
        let fake = try FakeSessions()
        let old = L.window(used: 100, minutes: 300, resets: 50)
        try fake.write("a", [L.meta("a"), L.started("t1", at: 10), L.tokens(at: 40, primary: old), L.outOfQuota("t1", at: 60)])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.count == 1)
        #expect(reader.stops.first?.limit == nil)
    }

    @Test("Which limit it was, when no window is quite full")
    func likeliestLimit() {
        func limit(_ five: (used: Double, resets: Double)?, _ week: (used: Double, resets: Double)?) -> LoggedStop.Limit? {
            let windows = [
                five.map { LimitWindow(minutes: 300, usedPercent: $0.used, resetsAt: start + $0.resets) },
                week.map { LimitWindow(minutes: 10080, usedPercent: $0.used, resetsAt: start + $0.resets) },
            ]
            return StopFinder.limit(windows.compactMap { $0 }, stoppedAt: start)
        }
        #expect(limit((74, 3600), (30, 90000)) == .init(window: .fiveHour, resetsAt: start + 3600, isCertain: false))
        #expect(limit((74, 3600), (100, 90000)) == .init(window: .weekly, resetsAt: start + 90000, isCertain: true))
        // A plan with a weekly limit only.
        #expect(limit(nil, (97, 90000)) == .init(window: .weekly, resetsAt: start + 90000, isCertain: false))
        // The figures are from hours ago. The week was not used up then, and it is not to blame now.
        #expect(limit((60, -60), (20, 90000)) == nil)
        #expect(limit((100, -60), (100, 90000)) == .init(window: .weekly, resetsAt: start + 90000, isCertain: true))
    }

    @Test("L9: how much the conversation may do", arguments: [
        ("danger-full-access" as String?, #""never""# as String?, Access.full),
        ("danger-full-access", #""on-request""#, .full),
        ("workspace-write", #""on-request""#, .limited),
        ("workspace-write", #""never""#, .limited),
        ("read-only", #""untrusted""#, .limited),
        ("workspace-write", #"{"granular":{"rules":true}}"#, .limited),
        ("external-sandbox", #""never""#, .unreadable),
        ("something-new", #""on-request""#, .unreadable),
        (nil, #""on-request""#, .unreadable),
        ("workspace-write", nil, .unreadable),
        ("workspace-write", "123", .unreadable),
        ("workspace-write", #""something-new""#, .unreadable),
        ("workspace-write", "{}", .unreadable),
        ("workspace-write", #"{"granular":{}}"#, .unreadable),
        ("workspace-write", #"{"something-new":{"rules":true}}"#, .unreadable),
        ("danger-full-access", nil, .unreadable),
        ("danger-full-access", #""something-new""#, .unreadable),
    ])
    func access(sandbox: String?, approval: String?, expected: Access) throws {
        let fake = try FakeSessions()
        try fake.write("a", [
            L.meta("a"), L.started("t1", at: 10), L.context("t1", at: 10, sandbox: sandbox, approval: approval),
            L.tokens(at: 40), L.outOfQuota("t1", at: 60),
        ])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.first?.access == expected)
    }

    @Test("L9: the permission profile of newer versions: only a sandbox Codex builds from a list may stay limited", arguments: [
        ("workspace-write" as String?, Self.restricted, Access.limited),
        ("read-only", Self.restricted, .limited),
        ("danger-full-access", Self.restricted, .full),
        ("workspace-write", #"{"type":"disabled"}"#, .full),
        // Versions from 0.170 write the profile alone.
        (nil, #"{"type":"disabled"}"#, .full),
        (nil, #"{"type":"managed","file_system":{"type":"unrestricted"},"network":"enabled"}"#, .full),
        ("workspace-write", #"{"type":"managed","file_system":{"type":"unrestricted"},"network":"restricted"}"#, .full),
        (nil, Self.restricted, .unreadable),
        // Someone else's sandbox: we cannot see how much it opens.
        ("workspace-write", #"{"type":"external","network":"restricted"}"#, .unreadable),
        ("external-sandbox", #"{"type":"external","network":"restricted"}"#, .unreadable),
        ("workspace-write", #"{"type":"managed","file_system":{"type":"something-new"},"network":"restricted"}"#, .unreadable),
        ("workspace-write", #"{"type":"managed","network":"restricted"}"#, .unreadable),
        ("workspace-write", #"{"type":"something-new"}"#, .unreadable),
        ("workspace-write", "{}", .unreadable),
        ("workspace-write", #"{"type":null}"#, .unreadable),
        ("workspace-write", "null", .unreadable),
        ("workspace-write", #""managed""#, .unreadable),
        // What the profile does not know comes first: the sandbox can no longer make it full.
        ("danger-full-access", #"{"type":"something-new"}"#, .unreadable),
        ("danger-full-access", "{}", .unreadable),
        ("danger-full-access", "null", .unreadable),
    ])
    func accessWithProfile(sandbox: String?, profile: String, expected: Access) throws {
        let fake = try FakeSessions()
        try fake.write("a", [
            L.meta("a"), L.started("t1", at: 10), L.context("t1", at: 10, sandbox: sandbox, profile: profile),
            L.tokens(at: 40), L.outOfQuota("t1", at: 60),
        ])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.first?.access == expected)
    }

    @Test("Access is from the newest turn, and unreadable without any")
    func newestAccess() throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a"), L.started("t1", at: 10), L.context("t1", at: 10), L.completed("t1", at: 20),
                             L.started("t2", at: 30), L.context("t2", at: 30, sandbox: "danger-full-access", approval: #""never""#),
                             L.outOfQuota("t2", at: 60)])
        try fake.write("b", [L.meta("b"), L.started("t3", at: 10), L.outOfQuota("t3", at: 61)])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.access) == [.full, .unreadable])
    }

    @Test("L9: a turn that does not say what it may do is unreadable, whatever the one before said", arguments: [
        [], [L.context("t1", at: 31)],
    ], [false, true])
    func accessOfAnotherTurn(extra: [String], isAppended: Bool) throws {
        let fake = try FakeSessions()
        let before = [L.meta("a"), L.started("t1", at: 10), L.context("t1", at: 10), L.completed("t1", at: 20)]
        let after = [L.started("t2", at: 30)] + extra + [L.tokens(at: 59), L.outOfQuota("t2", at: 60)]
        var reader = fake.reader()
        if isAppended {
            try fake.write("a", before)
            _ = reader.scan(now: later)
            try fake.append("a", after)
        } else {
            try fake.write("a", before + after)
        }
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.access) == [.unreadable])
    }

    @Test("L9: the newest word of the same turn counts, also from a version that does not name the turn", arguments: [false, true])
    func accessWithinTheTurn(isAppended: Bool) throws {
        let fake = try FakeSessions()
        let unnamed = L.context("t2", at: 40).replacingOccurrences(of: #""turn_id":"t2","#, with: "")
        let before = [L.meta("a"), L.started("t1", at: 10), L.context("t1", at: 10, sandbox: "danger-full-access")]
        let after = [L.outOfQuota("t1", at: 20)]
        var reader = fake.reader()
        try fake.write("a", isAppended ? before : before + after)
        _ = reader.scan(now: later)
        if isAppended { try fake.append("a", after); _ = reader.scan(now: later) }
        #expect(reader.stops.map(\.access) == [.full])

        try fake.append("a", [L.started("t2", at: 30), L.context("t2", at: 30, sandbox: "danger-full-access"), unnamed,
                              L.outOfQuota("t2", at: 60)])
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.access) == [.limited])
        var fresh = fake.reader()
        _ = fresh.scan(now: later)
        #expect(fresh.stops.map(\.access) == [.limited])
    }

    @Test("L10: where a conversation was started")
    func origins() throws {
        let origins: [(String, String, String?, SessionHead.Origin)] = [
            ("Codex Desktop", #""vscode""#, nil, .desktop),
            ("codex_work_desktop", #""vscode""#, "user", .desktop),
            ("codex_exec", #""exec""#, nil, .other),
            ("codex_cli_rs", #""cli""#, "user", .other),
            ("codex_vscode", #""vscode""#, nil, .other),
            ("something new", #""vscode""#, nil, .unknown),
            ("Codex Desktop", #""vscode""#, "automation", .unknown),
            ("Codex Desktop", #"{"custom":"thing"}"#, nil, .desktop),
        ]
        for (originator, source, threadSource, expected) in origins {
            let line = L.meta("a", originator: originator, source: source, threadSource: threadSource)
            #expect(SessionHead(line: Data(line.utf8))?.origin == expected, "\(originator) \(source) \(threadSource ?? "-")")
        }
        #expect(SessionHead(line: Data(L.meta("a", originator: nil).utf8))?.origin == .unknown)
        #expect(SessionHead(line: Data(L.started("t1", at: 0).utf8)) == nil)
    }

    @Test("The command line is left alone, an unknown program is marked")
    func originsOfStops() throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a", originator: "codex_exec", source: #""exec""#)] + L.stoppedTurn("t1", from: 10, to: 60))
        try fake.write("b", [L.meta("b", originator: "something new")] + L.stoppedTurn("t2", from: 10, to: 60))
        var reader = fake.reader()
        let events = reader.scan(now: later)
        #expect(reader.stops.map(\.conversation) == ["b"])
        #expect(reader.stops.first?.originIsKnown == false)
        #expect(events.count == 2)
    }

    @Test("10.2: conversations with nothing to do, the last used one first")
    func idle() throws {
        let sessions = try FakeSessions()
        let turns: [(String, String, [String])] = [
            ("completed", "Codex Desktop", [L.completed("t", at: 20)]), ("failed", "Codex Desktop", [L.completed("t", at: 30, error: #""other""#)]),
            ("running", "Codex Desktop", []), ("stopped", "Codex Desktop", [L.aborted("t", at: 20)]),
            ("exhausted", "Codex Desktop", [L.outOfQuota("t", at: 20)]), ("terminal", "codex_exec", [L.completed("t", at: 20)]),
        ]
        for (id, originator, end) in turns {
            try sessions.write(id, [L.meta(id, originator: originator), L.started("t-" + id, at: 10)] + end.map { $0.replacing(#""t""#, with: "\"t-\(id)\"") })
        }
        try sessions.write("sub", [L.subtask("sub", of: "completed"), L.started("t-sub", at: 10), L.completed("t-sub", at: 40)])
        try sessions.setNames([#"{"id":"failed","thread_name":"Moss"}"#])
        var reader = sessions.reader()
        _ = reader.scan(now: FakeSessions.start + 100)
        #expect(reader.idle == [
            Conversation(id: "failed", title: "Moss", lastUsed: FakeSessions.start + 30),
            Conversation(id: "completed", title: "garden", lastUsed: FakeSessions.start + 20),
        ])
    }

    @Test("L11: names, renames, and the folder when there is none")
    func names() throws {
        let fake = try FakeSessions()
        for id in ["a", "b", "c"] {
            try fake.write(id, [L.meta(id)] + L.stoppedTurn("t\(id)", from: 10, to: 60))
        }
        try fake.setNames([
            #"{"id":"a","thread_name":"First name","updated_at":"2026-05-08T12:00:00Z"}"#,
            "not json",
            #"{"id":"a","thread_name":"Watering plan","updated_at":"2026-05-08T12:01:00Z"}"#,
            #"{"id":"b","thread_name":"  ","updated_at":"2026-05-08T12:01:00Z"}"#,
        ])
        var reader = fake.reader()
        #expect(titles(reader.scan(now: later)) == ["a": "Watering plan", "b": "garden", "c": "garden"])
        #expect(reader.scan(now: later).isEmpty)
        try fake.setNames([#"{"id":"c","thread_name":"Pond","updated_at":"2026-05-08T12:02:00Z"}"#, #"{"id":"a","thread_name":"Watering plan"}"#])
        #expect(titles(reader.scan(now: later)) == ["c": "Pond"])
    }

    private func titles(_ events: [LogEvent]) -> [String: String] {
        events.reduce(into: [:]) { titles, event in
            if case .stopped(let stop, let title) = event { titles[stop.conversation] = title }
        }
    }
}

@Suite("Files in any state")
struct FileTests {
    @Test("L7: a very long line, a line half written, an empty file, garbage")
    func oddFiles() throws {
        let fake = try FakeSessions()
        try fake.write("long", [
            L.meta("long"), L.started("t1", at: 10), L.context("t1", at: 10), L.tokens(at: 40), L.chatter(at: 50, length: 16 << 20),
            L.outOfQuota("t1", at: 60), L.chatter(at: 61, length: 700_000),
        ])
        try fake.write("half", [L.meta("half")] + L.stoppedTurn("t2", from: 10, to: 61))
        try fake.append("half", raw: String(L.started("t3", at: 70).dropLast(20)))
        try fake.write("empty", raw: Data())
        try fake.write("garbage", raw: Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 7) }))
        try fake.write("nonsense", [L.meta("nonsense"), #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":5}}"#, "{"])
        try fake.write("no newline", raw: Data(L.meta("no newline").utf8))
        var reader = fake.reader()
        let events = reader.scan(now: later)
        #expect(reader.stops.map(\.conversation) == ["long", "half"])
        #expect(events.count == 4)

        // The rest of the line arrives.
        try fake.append("half", raw: String(L.started("t3", at: 70).suffix(20)) + "\n")
        #expect(reader.scan(now: later) == [.turn(conversation: "half", TurnMark(
            id: "t3", rootID: "t3", end: .running, startedAt: start + 70, endedAt: nil, writtenAt: start + 70, starter: .user
        ))])
        #expect(reader.stops.map(\.conversation) == ["long"])
    }

    @Test("L8: compressed logs are left to Codex")
    func compressed() throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a")] + L.stoppedTurn("t1", from: 10, to: 60))
        var reader = fake.reader()
        #expect(reader.scan(now: later).count == 2)
        try FileManager.default.moveItem(atPath: fake.path("a"), toPath: fake.path("a") + ".zst")
        #expect(reader.scan(now: later).isEmpty)
        #expect(reader.stops.isEmpty)
    }

    @Test("Appended lines are followed, without reading the rest again")
    func following() throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a"), L.started("t1", at: 10), L.context("t1", at: 10), L.tokens(at: 40)])
        var reader = fake.reader()
        #expect(reader.scan(now: later).count == 1)

        try fake.append("a", [L.tokens(at: 50, limit: "premium"), L.outOfQuota("t1", at: 60)])
        var events = reader.check([fake.path("a"), "/somewhere/else.jsonl"])
        #expect(events.count == 2)
        #expect(reader.stops.first?.limit?.resetsAt == start + 3 * 3600)
        #expect(reader.stops.first?.access == .limited)

        try fake.append("a", [L.started("t2", at: 3 * 3600 + 90, trigger: #""queue""#), L.chatter(at: 3 * 3600 + 91)])
        events = reader.check([fake.path("a")])
        guard case .turn("a", let turn)? = events.first else { Issue.record("no turn"); return }
        #expect(events.count == 1)
        #expect(turn.id == "t2")
        #expect(turn.starter == .queue)
        #expect(reader.stops.isEmpty)

        try fake.append("a", [L.tokens(at: 3 * 3600 + 100, used: 100), L.outOfQuota("t2", at: 3 * 3600 + 101)])
        events = reader.check([fake.path("a")])
        guard case .turn("a", let ended)? = events.first else { Issue.record("no turn"); return }
        #expect(ended.starter == .queue)
        #expect(ended.startedAt == start + 3 * 3600 + 90)
        #expect(reader.stops.map(\.turn) == ["t2"])
    }

    @Test("Figures written long before the first look are found when the stop comes")
    func figuresFoundLate() throws {
        let fake = try FakeSessions()
        try fake.write("a", [
            L.meta("a"), L.started("t1", at: 10), L.tokens(at: 40), L.completed("t1", at: 50),
            L.started("t2", at: 60), L.context("t2", at: 60),
        ])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        try fake.append("a", [L.outOfQuota("t2", at: 70)])
        _ = reader.scan(now: later)
        #expect(reader.stops.first?.limit?.resetsAt == start + 3 * 3600)
    }

    @Test("A file that got shorter is read from the start")
    func shorter() throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a"), L.chatter(at: 5, length: 5000)] + L.stoppedTurn("t1", from: 10, to: 60))
        var reader = fake.reader()
        _ = reader.scan(now: later)
        try fake.write("a", [L.meta("a")] + L.stoppedTurn("t2", from: 100, to: 160), touched: 200)
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.turn) == ["t2"])
    }

    @Test("Old logs are not opened, however old their folder")
    func age() throws {
        let fake = try FakeSessions()
        try fake.write("old", [L.meta("old")] + L.stoppedTurn("t1", from: 10, to: 60), day: "01", touched: -9 * 24 * 3600)
        try fake.write("used", [L.meta("used")] + L.stoppedTurn("t2", from: 10, to: 60), day: "01")
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.conversation) == ["used"])
    }

    @Test("Two logs for one conversation: the newer turn counts")
    func twoLogs() throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a")] + L.stoppedTurn("t1", from: 10, to: 60))
        try fake.write("a", [L.meta("a"), L.started("t2", at: 90)], day: "09")
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.isEmpty)
    }

    @Test("A log that could not be read is read again, even when it does not change any more")
    func readsAgain() throws {
        struct Trouble: Error {}
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a")] + L.stoppedTurn("t1", from: 10, to: 60))
        let failures = Counter()
        var reader = LogReader(home: fake.home) { path in
            guard failures.next() > 1 else { throw Trouble() }
            return try ConversationLog(path: path)
        }
        #expect(reader.scan(now: later).isEmpty)
        #expect(reader.scan(now: later).count == 2)
        #expect(reader.stops.map(\.turn) == ["t1"])
        // Once is enough from then on.
        _ = reader.scan(now: later)
        #expect(failures.next() == 3)
    }

    @Test("A folder that is not there is no trouble")
    func nothingThere() {
        var reader = LogReader(home: CodexHome(path: "/nonexistent/codex"))
        #expect(reader.scan(now: later).isEmpty)
    }

    @Test("The watcher reports what is there and what comes")
    func watching() async throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a"), L.started("t1", at: 10)])
        let watcher = LogWatcher(home: fake.home, interval: .milliseconds(20), now: { later })
        await watcher.start()
        var events = watcher.events.makeAsyncIterator()
        guard case .turn("a", _)? = await events.next() else { Issue.record("no turn"); return }
        #expect(await events.next() == .caughtUp)
        try fake.append("a", [L.outOfQuota("t1", at: 60)])
        _ = await events.next()
        guard case .stopped(let stop, "garden")? = await events.next() else { Issue.record("no stop"); return }
        #expect(stop.turn == "t1")
        await watcher.stop()
    }

    @Test("E9: a log that cannot be read right now gets another chance before the work begins, but not for ever", arguments: [2, 1000])
    func keepsTrying(failures: Int) async throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a")] + L.stoppedTurn("t1", from: 10, to: 60))
        let attempts = Counter()
        let watcher = LogWatcher(home: fake.home, interval: .milliseconds(5), now: { later }, open: { path in
            if attempts.next() <= failures { throw CocoaError(.fileReadNoPermission) }
            return try ConversationLog(path: path)
        })
        await watcher.start()
        var before = 0
        for await event in watcher.events {
            if event == .caughtUp { break }
            before += 1
        }
        #expect(before == (failures == 2 ? 2 : 0))
        await watcher.stop()
    }
}

@Suite("Copies and subtasks")
struct FamilyTests {
    @Test("L5: a branch does not repeat the stop it copied")
    func branch() throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a")] + L.stoppedTurn("t1", from: 10, to: 60))
        // The lines are written when the branch is made, but the turn kept its own time.
        let copy = [L.meta("b", at: 500), L.started("t1", at: 500), L.tokens(at: 500), L.outOfQuota("t1", at: 500, endedAt: 60)]
        try fake.write("b", copy)
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.conversation) == ["a"])

        try fake.append("b", L.stoppedTurn("t5", from: 600, to: 660))
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.conversation) == ["a", "b"])
    }

    @Test("A copy without its own time is still the same stop")
    func copyWithoutTime() throws {
        let fake = try FakeSessions()
        let stop = L.line(60, "event_msg", #"{"type":"task_complete","turn_id":"t1","error":{"codex_error_info":"usage_limit_exceeded"}}"#)
        let copy = stop.replacingOccurrences(of: L.stamp(60), with: L.stamp(500))
        try fake.write("b", [L.meta("b", at: 500), copy])
        try fake.write("a", [L.meta("a"), stop])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.conversation) == ["a"])
    }

    @Test("A turn that ends in the second its log began is not a copy")
    func sameSecond() throws {
        let fake = try FakeSessions()
        try fake.write("a", [L.meta("a", at: 0.79), L.started("t1", at: 0.8), L.outOfQuota("t1", at: 0.9)])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.count == 1)
    }

    /// The main conversation's turn and how it ends, next to a subtask that stopped after 60 seconds.
    private func family(_ mainEnd: [String], subtaskEnd: Double = 60, hasRoot: Bool = true) throws -> [LoggedStop] {
        let fake = try FakeSessions()
        let main = [L.meta("main"), L.started("t1", at: 10, hasRoot: hasRoot), L.context("t1", at: 10, sandbox: "danger-full-access", approval: #""never""#)]
        try fake.write("main", main + mainEnd)
        try fake.write("sub", [
            L.subtask("sub", of: "main", at: 20), L.started("s1", root: "t1", at: 20, hasRoot: hasRoot), L.context("s1", at: 20),
            L.tokens(at: subtaskEnd - 1), L.outOfQuota("s1", root: "t1", at: subtaskEnd, hasRoot: hasRoot),
        ])
        var reader = fake.reader()
        _ = reader.scan(now: later)
        return reader.stops
    }

    @Test("L6: a subtask stops, and what becomes of its main conversation", arguments: [true, false])
    func subtask(hasRoot: Bool) throws {
        let both = try family([L.tokens(at: 61), L.outOfQuota("t1", at: 62, hasRoot: hasRoot)], hasRoot: hasRoot)
        #expect(both.map(\.conversation) == ["main"])
        #expect(both.map(\.turn) == ["t1"])

        let finishedBefore = try family([L.completed("t1", at: 40, hasRoot: hasRoot)], hasRoot: hasRoot)
        #expect(finishedBefore.map(\.conversation) == ["main"])
        #expect(finishedBefore.map(\.turn) == ["t1"])
        #expect(finishedBefore.first?.stoppedAt == start + 60)
        #expect(finishedBefore.first?.limit?.resetsAt == start + 3 * 3600)
        // The message goes to the main conversation, so its access counts.
        #expect(finishedBefore.first?.access == .full)

        #expect(try family([L.completed("t1", at: 90, hasRoot: hasRoot)], hasRoot: hasRoot).isEmpty)
        #expect(try family([L.aborted("t1", at: 90)], hasRoot: hasRoot).isEmpty)
        #expect(try family([L.aborted("t1", at: 40)], hasRoot: hasRoot).isEmpty)
        #expect(try family([], hasRoot: hasRoot).isEmpty)
        #expect(try family([L.completed("t1", at: 40, error: #""server_overloaded""#, hasRoot: hasRoot)], hasRoot: hasRoot).isEmpty)
        #expect(try family([L.completed("t1", at: 65, hasRoot: hasRoot), L.started("t2", at: 70, hasRoot: hasRoot)], hasRoot: hasRoot).isEmpty)
        #expect(try family([L.completed("t1", at: 40, hasRoot: hasRoot), L.started("t2", at: 70), L.completed("t2", at: 80)], hasRoot: true).isEmpty)
    }

    @Test("Ended in the same second: the order still counts")
    func closeCall() throws {
        #expect(try family([L.completed("t1", at: 60.2)], subtaskEnd: 60.6).count == 1)
        #expect(try family([L.completed("t1", at: 60.6)], subtaskEnd: 60.2).isEmpty)
    }

    @Test("Several subtasks, also of subtasks, are one stop in the main conversation")
    func manySubtasks() throws {
        let fake = try FakeSessions()
        try fake.write("main", [L.meta("main"), L.started("t1", at: 10), L.context("t1", at: 10), L.completed("t1", at: 40)])
        try fake.write("one", [L.subtask("one", of: "main", at: 20)] + L.stoppedTurn("s1", root: "t1", from: 20, to: 70))
        try fake.write("two", [L.subtask("two", of: "main", at: 20)] + L.stoppedTurn("s2", root: "t1", from: 20, to: 60))
        try fake.write("deep", [L.subtask("deep", of: "one", family: "main", at: 30, depth: 2)] + L.stoppedTurn("s3", root: "t1", from: 30, to: 80))
        var reader = fake.reader()
        let events = reader.scan(now: later)
        #expect(reader.stops.map(\.conversation) == ["main"])
        #expect(reader.stops.first?.stoppedAt == start + 60)
        // The main conversation's turn and one stop. Subtasks' turns are nobody's business.
        #expect(events.count == 2)

        // Without the log in between, the family name still leads to the main conversation.
        try FileManager.default.removeItem(atPath: fake.path("one"))
        try FileManager.default.removeItem(atPath: fake.path("two"))
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.conversation) == ["main"])
        #expect(reader.stops.first?.stoppedAt == start + 80)
    }

    @Test("Without its main conversation a subtask is only pointed out")
    func orphan() throws {
        let fake = try FakeSessions()
        try fake.write("sub", [L.subtask("sub", of: "main", at: 20)] + L.stoppedTurn("s1", root: "t1", from: 20, to: 60))
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.first?.conversation == "main")
        #expect(reader.stops.first?.turn == "t1")
        #expect(reader.stops.first?.originIsKnown == false)
        #expect(reader.stops.first?.access == .unreadable)
    }

    @Test("Codex's own helpers and subtasks of the command line are ignored")
    func helpers() throws {
        let fake = try FakeSessions()
        try fake.write("reviewer", [L.meta("reviewer", source: #"{"subagent":{"other":"guardian"}}"#, threadSource: "guardian_review")]
            + L.stoppedTurn("r1", from: 10, to: 60))
        try fake.write("tool", [L.meta("tool", source: #"{"subagent":"review"}"#)] + L.stoppedTurn("r2", from: 10, to: 60))
        try fake.write("cli", [L.meta("cli", originator: "codex_exec", source: #""exec""#), L.started("t1", at: 10), L.completed("t1", at: 40)])
        try fake.write("sub", [L.subtask("sub", of: "cli", at: 20)] + L.stoppedTurn("s1", root: "t1", from: 20, to: 60))
        var reader = fake.reader()
        #expect(reader.scan(now: later).isEmpty)
        #expect(reader.stops.isEmpty)
    }

    @Test("Parents that go round in circles do not hang")
    func circle() throws {
        let fake = try FakeSessions()
        try fake.write("x", [L.subtask("x", of: "y", family: "z", at: 20)] + L.stoppedTurn("s1", root: "t1", from: 20, to: 60))
        try fake.write("y", [L.subtask("y", of: "x", family: "z", at: 20)] + L.stoppedTurn("s2", root: "t1", from: 20, to: 61))
        var reader = fake.reader()
        _ = reader.scan(now: later)
        #expect(reader.stops.map(\.conversation) == ["z"])
    }
}
