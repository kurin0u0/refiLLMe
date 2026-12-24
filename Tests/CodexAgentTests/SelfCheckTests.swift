@testable import CodexAgent
import Foundation
import RefillCore
import Testing

/// What a Codex answers that works the way we know. The refusals are those of a real 0.180.
private enum Usual {
    static let answers = [
        ("account/rateLimits/read", #""result":{"ordinaryUsageAllowed":true}"#),
        ("thread/turns/list", #""result":{"data":[{"id":"t1","status":"completed"}]}"#),
        ("thread/queue/list", #""result":{"data":[],"nextCursor":null}"#),
        ("thread/queue/delete", #""result":{"deleted":false}"#),
    ]
    static let refusals = [
        "account/rateLimits/read": refusal(-32600, "codex account authentication required to read rate limits"),
        "thread/turns/list": refusal(-32600, "thread not loaded: x"),
        "thread/queue/list": refusal(-32603, "failed to read thread: no rollout found for thread id x"),
        "thread/queue/delete": refusal(-32603, "failed to read thread: no rollout found for thread id x"),
    ]

    static func refusal(_ code: Int, _ message: String) -> String { #""error":{"code":\#(code),"message":"\#(message)"}"# }

    static func answers(except changes: [String: String] = [:]) -> [(String, String)] {
        answers.enumerated().map { index, answer in (answer.0, "{\"id\":\(index + 2),\(changes[answer.0] ?? answer.1)}") }
    }
}

@Suite("10.3: the self-check")
struct SelfCheckTests {
    private let sessions: FakeSessions

    init() throws { sessions = try FakeSessions() }

    private func sample(isUnderstood: Bool = true) throws -> SelfCheck.Sample {
        try sessions.write("c1", [L.meta("c1", version: "0.180.0")] + (isUnderstood ? [L.started("t1", at: 1)] : []))
        return try #require(SelfCheck.Sample(home: sessions.home, version: .oldestSupported, now: FakeSessions.start))
    }

    private func verdict(help: String = FakeCodex.queueHelp, _ changes: [String: String] = [:], _ sample: SelfCheck.Sample? = nil) async throws
        -> SelfCheck.Verdict {
        let fake = try FakeCodex(help: help, answers: Usual.answers(except: changes))
        return await SelfCheck.run(fake.command, sample: sample)
    }

    @Test("Nothing is wrong with a Codex we know, with or without an answer to everything")
    func fine() async throws {
        #expect(try await verdict() == .fine)
        #expect(try await verdict([:], sample()) == .fine)
        #expect(try await verdict(Usual.refusals, sample()) == .fine)
        // A plan without limits.
        #expect(try await verdict(["account/rateLimits/read": #""result":{"rateLimits":{"primary":null,"secondary":null}}"#]) == .fine)
        // Nothing to compare with, or it has only just begun.
        for data in ["[]", #"[{"id":"t1","status":"inProgress"}]"#] {
            #expect(try await verdict(["thread/turns/list": "\"result\":{\"data\":\(data)}"], sample(isUnderstood: false)) == .fine)
        }
    }

    @Test("It asks about the newest conversation, and deletes nothing that exists")
    func questions() async throws {
        let fake = try FakeCodex(answers: Usual.answers())
        #expect(await SelfCheck.run(fake.command, sample: try sample()) == .fine)
        let requests = fake.requests
        #expect(requests.count { $0.contains(#""threadId":"c1""#) } == 2)
        #expect(requests.last?.contains("thread/queue/delete") == true && requests.last?.contains("c1") == false)
        #expect(fake.arguments.isEmpty)
    }

    @Test("A question it no longer knows", arguments: Usual.answers.map(\.0))
    func unknownQuestion(method: String) async throws {
        let refusals = [
            Usual.refusal(-32600, "Invalid request: unknown variant `\(method)`"), Usual.refusal(-32600, "Invalid request: missing field `x`"),
            Usual.refusal(-32601, "unknown method"), Usual.refusal(-32602, "invalid params"), #""result":[]"#,
        ]
        for refusal in refusals {
            guard case .broken = try await verdict([method: refusal], sample()) else { Issue.record("not noticed: \(refusal)"); continue }
        }
    }

    @Test("Answers that mean something else now")
    func strangeAnswers() async throws {
        #expect(try await verdict(help: "Usage: codex queue <TEXT>") == .broken("codex queue has changed"))
        #expect(try await verdict(["account/rateLimits/read": #""result":{"limits":[]}"#]) == .broken("unexpected answer to account/rateLimits/read"))
        #expect(try await verdict(["thread/turns/list": #""result":{"data":[{"id":"t1","status":"resting"}]}"#])
            == .broken("unexpected answer to thread/turns/list"))
        // Codex knows a turn that we cannot see.
        #expect(try await verdict([:], sample(isUnderstood: false)) == .broken("the logs have changed"))
    }

    @Test("No answer says nothing")
    func noAnswer() async throws {
        let gone = try FakeCodex(server: "exit 3")
        #expect(await SelfCheck.run(gone.command, sample: nil) == .unsure("no answer"))
        let silent = try FakeCodex()
        #expect(await SelfCheck.run(silent.command, sample: nil, limit: .milliseconds(400)) == .unsure("no answer"))
        #expect(await SelfCheck.run(CodexCommand(path: "/nonexistent/codex"), sample: nil) == .unsure("codex queue does not run"))
    }

    @Test("Our reading is tried on a log of this very version, if there is one")
    func samples() throws {
        func sample(_ minor: Int) -> SelfCheck.Sample? {
            SelfCheck.Sample(home: sessions.home, version: CodexVersion(major: 0, minor: minor, patch: 0), now: FakeSessions.start + 100)
        }
        #expect(sample(180) == nil)
        try sessions.write("new", [L.meta("new", version: "0.180.0"), L.started("t1", at: 1)], touched: 10)
        try sessions.write("old", [L.meta("old", version: "0.170.0"), L.started("t2", at: 1)], touched: 20)
        #expect(sample(180)?.conversation == "new" && sample(180)?.writer == "0.180.0" && sample(180)?.isUnderstood == true)
        #expect(sample(181)?.conversation == "old")

        // Nothing of it can be read, so only the name of the file says whose log it is.
        let id = "01a2a489-2371-7bb0-92bb-44eb1f2e2fc2"
        try sessions.write(id, [#"{"kind":"something new"}"#], touched: 30)
        let strange = try #require(sample(181))
        #expect(strange.conversation == id && strange.writer == nil && !strange.isUnderstood)
    }
}

@Suite("10.3: after an update of Codex")
struct UpdateTests {
    private let sessions: FakeSessions
    private let fake: FakeCodex
    private let finder: CodexFinder

    init() throws {
        let sessions = try FakeSessions()
        let fake = try FakeCodex(answers: Usual.answers())
        self.sessions = sessions
        self.fake = fake
        finder = CodexFinder(clientVersion: "1", home: sessions.home) { [folder = fake.folder] in [folder] }
    }

    private var checks: Int { fake.requests.count { $0.contains(#""initialize""#) } }

    private func write(_ id: String, version: String) throws {
        try sessions.write(id, [L.meta(id, version: version), L.started("t1", at: 1)], touched: Date().timeIntervalSince(FakeSessions.start))
    }

    @Test("Checked once, and again when the command or the logs are new")
    func once() async throws {
        #expect(await finder.command() != nil)
        #expect(await finder.health().status == .ready(version: "0.180.0"))
        #expect(checks == 1)
        try write("a", version: "0.179.0")
        #expect(await finder.health().status == .ready(version: "0.180.0"))
        #expect(checks == 2)
        try write("b", version: "0.180.0")
        _ = await finder.health()
        _ = await finder.health()
        #expect(await finder.command() != nil)
        #expect(checks == 3)
        try fake.update(answers: Usual.answers() + [("something else", "x")])
        #expect(await finder.command() != nil)
        #expect(checks == 4)
    }

    @Test("A log that does not tell who has written it is tried as well, after a check without any log too")
    func unreadableLog() async throws {
        #expect(await finder.health().status == .ready(version: "0.180.0"))
        _ = await finder.health()
        #expect(checks == 1)
        // Codex knows a finished turn there, and we find none.
        try sessions.write("c1", [#"{"something":"new"}"#], touched: Date().timeIntervalSince(FakeSessions.start))
        #expect(await finder.health().status == .incompatible)
        #expect(checks == 2)
        #expect(await finder.command() == nil)
    }

    @Test("A Codex that has changed is not used, until it works again")
    func incompatible() async throws {
        #expect(await finder.command() != nil)
        try fake.update(answers: Usual.answers(except: ["thread/queue/list": Usual.refusal(-32601, "unknown method")]))
        #expect(await finder.command() == nil)
        #expect(await finder.health().status == .incompatible)
        let count = checks
        #expect(await finder.command() == nil)
        #expect(checks == count)

        try fake.update(answers: Usual.answers())
        #expect(await finder.health().status == .ready(version: "0.180.0"))
        #expect(await finder.command() != nil)
    }

    @Test("Without an answer, what was known before still holds")
    func silence() async throws {
        let flag = fake.folder + "/silent"
        let queueList = Usual.refusal(-32601, "unknown method")
        let server = """
            [ -e "\(flag)" ] && exit 3
            read -r line; echo '{"id":1,"result":{}}'; read -r line; read -r line; echo '{"id":2,\(queueList)}'; read -r line
            """
        try fake.update(server: server)
        #expect(await finder.health().status == .incompatible)
        try Data().write(to: URL(fileURLWithPath: flag))
        #expect(await finder.health().status == .incompatible)
        #expect(await finder.command() == nil)

        try fake.update(server: "exit 3 # new")
        #expect(await finder.health().status == .ready(version: "0.180.0"))
        #expect(await finder.command() != nil)
    }
}
