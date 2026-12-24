@testable import CodexAgent
import Foundation
import RefillCore
import Testing

/// A made-up `codex`: a small shell script that answers the way each test wants. Gone with the object.
private final class FakeCodex: Sendable {
    let folder: String
    var command: CodexCommand { CodexCommand(path: folder + "/codex") }

    /// `queue` runs for `codex queue …`, `answers` maps a part of a request to the answer to it.
    init(queue: String = "exit 0", answers: [(String, String)] = [], server: String? = nil) throws {
        folder = NSTemporaryDirectory() + "refillme-codex-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let cases = answers.map { "*'\($0.0)'*) echo '\($0.1)';;" }.joined(separator: "\n")
        let server = server ?? """
            while read -r line; do
              echo "$line" >> "\(folder)/requests"
              case "$line" in
              *'"initialize"'*) echo '{"id":1,"result":{"userAgent":"made up"}}';;
              \(cases)
              esac
            done
            """
        let script = """
            #!/bin/sh
            case "$1" in
            --version) echo "codex-cli 0.180.0";;
            queue) printf '%s\\n' "$@" > "\(folder)/arguments"; \(queue);;
            app-server) \(server);;
            esac
            """
        try Data(script.utf8).write(to: URL(fileURLWithPath: folder + "/codex"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder + "/codex")
        try waitUntilItRuns()
    }

    /// Linux refuses to run a file that anybody still has open for writing. A command that another test starts
    /// at this very moment can hold on to ours for a blink. Once it has run, nothing can get in the way any more.
    private func waitUntilItRuns() throws {
        var attempts = 0
        while true {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command.path)
            process.arguments = ["--version"]
            process.standardOutput = FileHandle.nullDevice
            do {
                try process.run()
                return process.waitUntilExit()
            } catch {
                attempts += 1
                if attempts == 100 { throw error }
                usleep(10_000)
            }
        }
    }

    deinit { try? FileManager.default.removeItem(atPath: folder) }

    var arguments: [String] { lines(of: "arguments") }
    var requests: [String] { lines(of: "requests") }

    private func lines(of file: String) -> [String] {
        (try? String(contentsOfFile: folder + "/" + file, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
    }

    func connector(limit: Duration = .seconds(20)) -> CodexConnector {
        var options = CodexConnector.Options()
        options.questionLimit = limit
        options.sendLimit = limit
        return CodexConnector(home: CodexHome(path: folder), codex: { self.command }, open: { _, _ in }, options: options)
    }
}

@Suite("Sending")
struct SendingTests {
    @Test("Q1: the command and its answer")
    func queued() async throws {
        let fake = try FakeCodex(queue: "echo 'Queued message 01a2-f3 for thread c-1.'")
        #expect(await fake.connector().send("[refiLLMe] go on; $HOME 'x'", to: "c-1", ifWanted: { true }) == .queued(item: "01a2-f3"))
        #expect(fake.arguments == ["queue", "--thread", "c-1", "--message", "[refiLLMe] go on; $HOME 'x'"])
    }

    @Test("A message always says where it comes from")
    func marked() async throws {
        let fake = try FakeCodex(queue: "echo 'something else'")
        #expect(await fake.connector().send("go on", to: "c-1", ifWanted: { true }) == .queued(item: nil))
        #expect(fake.arguments.last == "[refiLLMe] go on")
        #expect(ContinueMessage.isOurs(ContinueMessage.english))
        #expect(ContinueMessage.isOurs(ContinueMessage.chinese))
    }

    @Test("Q1: an error is told apart from a command that never ran")
    func failures() async throws {
        let failing = try FakeCodex(queue: "echo 'thread not found' >&2; exit 1")
        #expect(await failing.connector().send("x", to: "c-1", ifWanted: { true }) == .failed("exit 1: thread not found"))

        let missing = CodexConnector(
            home: CodexHome(path: "/nonexistent"), codex: { CodexCommand(path: "/nonexistent/codex") }, open: { _, _ in }
        )
        guard case .notStarted = await missing.send("x", to: "c-1", ifWanted: { true }) else { Issue.record("should not have started"); return }

        let nowhere = CodexConnector(home: CodexHome(path: "/nonexistent"), codex: { nil }, open: { _, _ in })
        #expect(await nowhere.send("x", to: "c-1", ifWanted: { true }) == .notStarted("Codex was not found"))

        let ready = try FakeCodex()
        #expect(await ready.connector().send("x", to: "c-1", ifWanted: { false }) == .notStarted("no longer wanted"))
        #expect(ready.requests.isEmpty)
        #expect(await nowhere.quota() == .unreadable("could not start: Codex was not found"))
    }

    @Test("Q1: too slow or killed is unclear")
    func cutShort() async throws {
        let slow = try FakeCodex(queue: "exec sleep 30")
        let began = ContinuousClock.now
        #expect(await slow.connector(limit: .milliseconds(300)).send("x", to: "c-1", ifWanted: { true }) == .unclear("cut short"))
        #expect(ContinuousClock.now - began < .seconds(20))

        let killed = try FakeCodex(queue: "kill -9 $$")
        #expect(await killed.connector().send("x", to: "c-1", ifWanted: { true }) == .unclear("cut short"))
    }

    @Test("Q1: a command that ignores the request to quit is stopped all the same")
    func stubborn() async throws {
        let fake = try FakeCodex(queue: "trap '' TERM; while :; do sleep 0.1; done")
        #expect(await fake.connector(limit: .milliseconds(300)).send("x", to: "c-1", ifWanted: { true }) == .unclear("cut short"))
    }

    @Test("Q1: a lot of output on both sides does not block")
    func muchOutput() async throws {
        let fake = try FakeCodex(queue: """
            i=0; while [ $i -lt 3000 ]; do echo "line $i with some text to fill the pipe"; echo "error $i with more text" >&2; i=$((i+1)); done
            echo 'Queued message last for thread c-1.'
            """)
        #expect(await fake.connector().send("x", to: "c-1", ifWanted: { true }) == .queued(item: "last"))
    }

    @Test("Q1: only so much of the output is kept")
    func cutsOutput() async throws {
        let result = await Command.run("/bin/sh", ["-c", "yes | head -n 100000"], limit: .seconds(20), most: 1000)
        guard case .ended(0, let output, _) = result else { Issue.record("\(result)"); return }
        #expect(output.utf8.count == 1000)
    }

    @Test("Q1: a command finds the surroundings of this program, unless it is given others")
    func surroundings() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["PATH"])
        guard case .ended(0, let ours, _) = await Command.run("/usr/bin/env", [], limit: .seconds(20)),
              case .ended(0, let given, _) = await Command.run("/usr/bin/env", [], environment: ["A": "b"], limit: .seconds(20))
        else { return #expect(Bool(false), "it did not run") }
        #expect(ours.contains("PATH=\(path)\n"))
        #expect(given.contains("A=b\n") && !given.contains("PATH="))
    }

    @Test("Links only take what can be a conversation")
    func links() {
        #expect(CodexConnector.link(to: "01a2-f3", quietly: true)?.absoluteString == "codex://threads/wake/01a2-f3")
        #expect(CodexConnector.link(to: "01a2-f3", quietly: false)?.absoluteString == "codex://threads/01a2-f3")
        #expect(CodexConnector.link(to: "../x?y", quietly: true) == nil)
    }
}

@Suite("Questions")
struct QuestionTests {
    private static let soon = Int(Date().timeIntervalSince1970) + 3600
    private static let nextWeek = soon + 5 * 86400

    private static func limits(_ allowed: String, five: (Int, Int)?, week: (Int, Int)?, byID: Bool = true) -> String {
        func window(_ figures: (Int, Int)?, _ minutes: Int) -> String {
            figures.map { #"{"usedPercent":\#($0.0),"windowDurationMins":\#(minutes),"resetsAt":\#($0.1)}"# } ?? "null"
        }
        let bucket = #"{"limitId":"codex","primary":\#(window(five, 300)),"secondary":\#(window(week, 10080))}"#
        let other = #"{"limitId":"other","primary":{"usedPercent":100,"windowDurationMins":300,"resetsAt":\#(soon + 9)},"secondary":null}"#
        let map = byID ? #""rateLimitsByLimitId":{"other":\#(other),"codex":\#(bucket)},"rateLimits":\#(other)"# : #""rateLimits":\#(bucket)"#
        return #"{"id":2,"result":{"ordinaryUsageAllowed":\#(allowed),\#(map)}}"#
    }

    private func quota(_ answer: String) async throws -> QuotaAnswer {
        try await FakeCodex(answers: [("account/rateLimits/read", answer)]).connector().quota()
    }

    @Test("Q2: what Codex says about going on comes first")
    func quota() async throws {
        let soon = Self.soon, nextWeek = Self.nextWeek
        let reset = Date(timeIntervalSince1970: Double(soon)), weekReset = Date(timeIntervalSince1970: Double(nextWeek))
        #expect(try await quota(Self.limits("true", five: (100, soon), week: (30, nextWeek))) == .available)
        #expect(try await quota(Self.limits("false", five: (100, soon), week: (30, nextWeek))) == .exhausted(.fiveHour, resetsAt: reset))
        #expect(try await quota(Self.limits("false", five: (10, soon), week: (100, nextWeek))) == .exhausted(.weekly, resetsAt: weekReset))
        #expect(try await quota(Self.limits("false", five: (100, soon), week: (100, nextWeek))) == .exhausted(.weekly, resetsAt: weekReset))
        // Not quite full, but certainly used up.
        #expect(try await quota(Self.limits("false", five: (99, soon), week: (30, nextWeek))) == .exhausted(.fiveHour, resetsAt: reset))
        #expect(try await quota(Self.limits("false", five: nil, week: nil)) == .unreadable("no more usage, but no reset time either"))
        // The time has come, but the server is a little behind. That does not make it a weekly limit.
        let past = soon - 7200
        #expect(try await quota(Self.limits("false", five: (100, past), week: (30, nextWeek)))
            == .exhausted(.fiveHour, resetsAt: Date(timeIntervalSince1970: Double(past))))
    }

    @Test("Q2: older versions only give figures")
    func olderQuota() async throws {
        let soon = Self.soon, nextWeek = Self.nextWeek
        let reset = Date(timeIntervalSince1970: Double(soon))
        #expect(try await quota(Self.limits("null", five: (99, soon), week: (30, nextWeek), byID: false)) == .available)
        #expect(try await quota(Self.limits("null", five: (100, soon), week: (30, nextWeek), byID: false)) == .exhausted(.fiveHour, resetsAt: reset))
        #expect(try await quota(Self.limits("null", five: (100, soon - 7200), week: (30, nextWeek), byID: false)) == .available)
        #expect(try await quota(Self.limits("null", five: nil, week: nil, byID: false)) == .unreadable("no figures"))
    }

    @Test("Q2: errors, silence and nonsense are unreadable")
    func noQuota() async throws {
        #expect(try await quota(#"{"id":2,"error":{"code":-32600,"message":"login needed"}}"#) == .unreadable("refused (-32600): login needed"))
        #expect(try await quota(#"{"id":2,"result":[]}"#) == .unreadable("unexpected answer to account/rateLimits/read"))
        let silent = try FakeCodex(answers: [])
        #expect(await silent.connector(limit: .milliseconds(400)).quota() == .unreadable("no answer"))
        let gone = try FakeCodex(server: "exit 3")
        #expect(await gone.connector().quota() == .unreadable("no answer"))
    }

    @Test("News and questions from Codex in between are passed over")
    func chatter() async throws {
        let answer = """
            {"method":"thread/started","params":{}}
            {"id":2,"method":"item/tool/requestUserInput","params":{}}
            not json
            {"id":7,"result":{}}
            """ + "\n" + Self.limits("true", five: (1, Self.soon), week: nil)
        #expect(try await quota(answer) == .available)
    }

    @Test("Whether the conversation has gone on")
    func movedOn() async throws {
        func ask(_ data: String) async throws -> MovedOnAnswer {
            let fake = try FakeCodex(answers: [("thread/turns/list", #"{"id":2,"result":{"data":\#(data)}}"#)])
            let answer = await fake.connector().movedOn("c-1", from: "t1", since: Date(timeIntervalSince1970: 1000))
            #expect(fake.requests.last?.contains(#""threadId":"c-1""#) == true)
            return answer
        }
        #expect(try await ask(#"[{"id":"t1","status":"failed","startedAt":900}]"#) == .no)
        // Only a subtask ran out of quota.
        #expect(try await ask(#"[{"id":"t1","status":"completed","startedAt":900}]"#) == .no)
        for status in ["interrupted", "inProgress"] {
            #expect(try await ask(#"[{"id":"t1","status":"\#(status)","startedAt":900}]"#)
                == .yes(NewTurn(id: "t1", startedAt: Date(timeIntervalSince1970: 900), starter: .unknown)), "\(status)")
        }
        #expect(try await ask(#"[{"id":"t2","status":"inProgress","startedAt":1100}]"#)
            == .yes(NewTurn(id: "t2", startedAt: Date(timeIntervalSince1970: 1100), starter: .unknown)))
        #expect(try await ask(#"[{"id":"t0","status":"completed"}]"#)
            == .yes(NewTurn(id: "t0", startedAt: Date(timeIntervalSince1970: 1000), starter: .unknown)))
        #expect(try await ask("[]") == .unreadable("no turns"))
    }

    private static func entry(_ id: String, _ text: String) -> String {
        #"{"id":"\#(id)","clientUserMessageId":"x","input":[{"type":"text","text":"\#(text)"}]}"#
    }

    @Test("Our message is found in the queue, also on a later page")
    func found() async throws {
        let fake = try FakeCodex(answers: [
            (#""cursor":"more""#, #"{"id":3,"result":{"data":[\#(Self.entry("q2", "[refiLLMe] go on"))],"nextCursor":null}}"#),
            ("thread/queue/list", #"{"id":2,"result":{"data":[\#(Self.entry("q1", "from the user"))],"nextCursor":"more"}}"#),
        ])
        #expect(await fake.connector().findQueued(in: "c-1") == .found(item: "q2"))
        #expect(fake.requests.first?.contains(#""experimentalApi":true"#) == true)

        let others = try FakeCodex(answers: [("thread/queue/list", #"{"id":2,"result":{"data":[\#(Self.entry("q1", "hello [refiLLMe]"))]}}"#)])
        let answer = await others.connector().findQueued(in: "c-1")
        #expect(answer == .missing)
        let refusing = try FakeCodex(answers: [("thread/queue/list", #"{"id":2,"error":{"code":-32601,"message":"unknown method"}}"#)])
        #expect(await refusing.connector().findQueued(in: "c-1") == .unreadable("refused (-32601): unknown method"))
    }

    @Test("Q3: taking a message back")
    func withdraw() async throws {
        func fake(list: String, deleted: String) throws -> FakeCodex {
            try FakeCodex(answers: [
                ("thread/queue/list", #"{"id":2,"result":{"data":[\#(list)]}}"#),
                ("thread/queue/delete", #"{"id":3,"result":\#(deleted)}"#),
            ])
        }
        let there = try fake(list: Self.entry("q9", "[refiLLMe] go on"), deleted: #"{"deleted":true}"#)
        #expect(await there.connector().withdraw(nil, from: "c-1") == .withdrawn)
        #expect(there.requests.last?.contains(#""queuedSubmissionId":"q9""#) == true)

        let taken = try fake(list: "", deleted: #"{"deleted":false}"#)
        #expect(await taken.connector().withdraw("q9", from: "c-1") == .gone)
        #expect(await taken.connector().withdraw(nil, from: "c-1") == .gone)

        let changed = try FakeCodex(answers: [("thread/queue/list", #"{"id":2,"error":{"code":-32601,"message":"unknown method"}}"#)])
        #expect(await changed.connector().withdraw("q9", from: "c-1") == .failed("refused (-32601): unknown method"))
    }

    @Test("The version of the command")
    func version() async throws {
        let fake = try FakeCodex()
        #expect(await fake.command.version()?.description == "0.180.0")
        withExtendedLifetime(fake) {}
        #expect(await CodexCommand(path: "/nonexistent/codex").version() == nil)
    }
}

@Suite("From the log to the list")
struct FollowTests {
    private let stop = LoggedStop(
        turn: "t1", conversation: "c", stoppedAt: FakeSessions.start, limit: nil, access: .limited, originIsKnown: true, folder: nil
    )

    @Test("What Codex says right after the stop counts, then what the log says, then a guess")
    func figures() {
        let start = FakeSessions.start
        let now = start + 5
        var known = stop
        known.limit = .init(window: .weekly, resetsAt: start + 90000, isCertain: false)

        let live = known.quotaStop(title: "x", live: .exhausted(.fiveHour, resetsAt: start + 7200), now: now)
        #expect(live.window == .fiveHour && live.resetsAt == start + 7200 && !live.resetIsEstimate)
        let logged = known.quotaStop(title: "x", live: .unreadable("offline"), now: now)
        #expect(logged.window == .weekly && logged.resetsAt == start + 90000 && logged.resetIsEstimate)
        #expect(known.quotaStop(title: "x", live: .available, now: now).resetsAt == start + 90000)
        let guessed = stop.quotaStop(title: "x", live: .unreadable("offline"), now: now)
        #expect(guessed.window == .fiveHour && guessed.resetsAt == start + 5 * 3600 && guessed.resetIsEstimate)
        #expect(stop.quotaStop(title: "x", live: .available, now: now).resetsAt == start)
    }

    @Test("An old stop has nothing to do with the limit that is used up today")
    func oldStop() {
        let start = FakeSessions.start
        let days = start + 4 * 86400
        var weekly = stop
        weekly.limit = .init(window: .weekly, resetsAt: days - 3600)
        #expect(!weekly.canUseLiveQuota(now: days))
        let told = weekly.quotaStop(title: "x", live: .exhausted(.fiveHour, resetsAt: days + 7200), now: days)
        #expect(told.window == .weekly && told.resetsAt == days - 3600)

        // Without any figures in the log, only good news helps.
        #expect(stop.canUseLiveQuota(now: days))
        #expect(stop.quotaStop(title: "x", live: .exhausted(.weekly, resetsAt: days + 7200), now: days).resetsAt == start + 5 * 3600)
        #expect(stop.quotaStop(title: "x", live: .available, now: days).resetsAt == start)
    }

    @Test("Events come out in order, with one question for stops at the same time")
    func events() async throws {
        let sessions = try FakeSessions()
        for id in ["a", "b"] {
            try sessions.write(id, [L.meta(id)] + L.stoppedTurn("t-" + id, from: 10, to: 60), touched: 60)
        }
        let resets = L.unix(1800)
        let fake = try FakeCodex(answers: [(
            "account/rateLimits/read",
            #"{"id":2,"result":{"ordinaryUsageAllowed":false,"rateLimits":{"primary":{"usedPercent":100,"windowDurationMins":300,"resetsAt":\#(resets)}}}}"#
        )])
        var options = CodexConnector.Options()
        options.now = { FakeSessions.start + 90 }
        let connector = CodexConnector(home: sessions.home, codex: { fake.command }, open: { _, _ in }, options: options)
        let following = Task { await connector.follow() }
        var stops: [QuotaStop] = []
        for await event in connector.events {
            if case .stopped(let stop) = event { stops.append(stop) }
            if event == .caughtUp(.codex) { break }
        }
        following.cancel()
        #expect(stops.map(\.conversation) == ["a", "b"])
        #expect(stops.allSatisfy { $0.resetsAt == Date(timeIntervalSince1970: Double(resets)) && $0.window == .fiveHour })
        #expect(fake.requests.count { $0.contains("rateLimits") } == 1)
    }
}
