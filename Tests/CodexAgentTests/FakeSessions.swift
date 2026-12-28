@testable import CodexAgent
import Foundation

/// A made-up Codex folder. The lines have the shape Codex 0.180 writes, the content is invented.
final class FakeSessions {
    let home: CodexHome
    /// Noon UTC on a day in May 2026.
    static let start = Date(timeIntervalSince1970: 1_778_241_600)

    init() throws {
        let folder = NSTemporaryDirectory() + "refillme-logs-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: folder + "/sessions/2026/05/08", withIntermediateDirectories: true)
        home = CodexHome(path: folder)
    }

    deinit { try? FileManager.default.removeItem(atPath: home.path) }

    func path(_ id: String, day: String = "08") -> String { "\(home.sessions)/2026/05/\(day)/rollout-2026-05-\(day)T12-00-00-\(id).jsonl" }

    /// Writes a log and gives it a date of last use.
    func write(_ id: String, _ lines: [String], day: String = "08", touched: TimeInterval = 0) throws {
        try write(id, raw: Data(lines.map { $0 + "\n" }.joined().utf8), day: day, touched: touched)
    }

    func write(_ id: String, raw: Data, day: String = "08", touched: TimeInterval = 0) throws {
        let path = path(id, day: day)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try raw.write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.modificationDate: Self.start + touched], ofItemAtPath: path)
    }

    func append(_ id: String, _ lines: [String], day: String = "08") throws {
        try append(id, raw: lines.map { $0 + "\n" }.joined(), day: day)
    }

    func append(_ id: String, raw: String, day: String = "08") throws {
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: path(id, day: day)))
        try file.seekToEnd()
        try file.write(contentsOf: Data(raw.utf8))
        try file.close()
    }

    func setNames(_ lines: [String]) throws {
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: URL(fileURLWithPath: home.names))
    }

    func reader() -> LogReader { LogReader(home: home) }
}

/// Lines of a log. Times are seconds after `FakeSessions.start`.
enum L {
    static func stamp(_ seconds: Double) -> String {
        (FakeSessions.start + seconds).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    static func unix(_ seconds: Double) -> Int { Int((FakeSessions.start + seconds).timeIntervalSince1970) }

    static func line(_ seconds: Double, _ type: String, _ payload: String) -> String {
        #"{"timestamp":"\#(stamp(seconds))","ordinal":7,"type":"\#(type)","payload":\#(payload)}"#
    }

    static func meta(
        _ id: String, at seconds: Double = 0, originator: String? = "Codex Desktop", source: String = #""vscode""#,
        threadSource: String? = nil, parent: String? = nil, family: String? = nil, folder: String = "/tmp/made-up/garden",
        version: String? = nil
    ) -> String {
        var fields = [#""session_id":"\#(family ?? id)""#, #""id":"\#(id)""#, #""timestamp":"\#(stamp(seconds))""#, #""cwd":"\#(folder)""#]
        if let originator { fields.append(#""originator":"\#(originator)""#) }
        fields.append(#""source":\#(source)"#)
        if let threadSource { fields.append(#""thread_source":"\#(threadSource)""#) }
        if let parent { fields.append(#""parent_thread_id":"\#(parent)""#) }
        if let version { fields.append(#""cli_version":"\#(version)""#) }
        return line(seconds, "session_meta", "{" + fields.joined(separator: ",") + "}")
    }

    static func subtask(_ id: String, of parent: String, family: String? = nil, at seconds: Double = 0, depth: Int = 1) -> String {
        let source = #"{"subagent":{"thread_spawn":{"parent_thread_id":"\#(parent)","depth":\#(depth),"agent_nickname":"Moss"}}}"#
        return meta(id, at: seconds, source: source, threadSource: "subagent", parent: parent, family: family ?? parent)
    }

    static func started(_ turn: String, root: String? = nil, at seconds: Double, trigger: String = "null", hasRoot: Bool = true) -> String {
        let rootField = hasRoot ? #""root_turn_id":"\#(root ?? turn)","# : ""
        let attribution = hasRoot ? #""turn_attribution":{"turn_id":"\#(turn)","turn_trigger":\#(trigger)},"# : ""
        return line(seconds, "event_msg", #"{"type":"task_started",\#(attribution)"turn_id":"\#(turn)",\#(rootField)"started_at":\#(unix(seconds))}"#)
    }

    /// `profile` is the whole object, as newer versions write it next to the sandbox.
    static func context(
        _ turn: String, at seconds: Double, sandbox: String? = "workspace-write", approval: String? = #""on-request""#, profile: String? = nil
    ) -> String {
        var fields = [#""turn_id":"\#(turn)""#]
        if let approval { fields.append(#""approval_policy":\#(approval)"#) }
        if let sandbox { fields.append(#""sandbox_policy":{"type":"\#(sandbox)"}"#) }
        if let profile { fields.append(#""permission_profile":\#(profile)"#) }
        return line(seconds, "turn_context", "{" + fields.joined(separator: ",") + "}")
    }

    static func window(used: Double, minutes: Int?, resets seconds: Double) -> String {
        let length = minutes.map { #""window_minutes":\#($0),"# } ?? ""
        return #"{"used_percent":\#(used),\#(length)"resets_at":\#(unix(seconds))}"#
    }

    static func tokens(at seconds: Double, limit: String = "codex", primary: String = "null", secondary: String = "null") -> String {
        line(seconds, "event_msg", #"{"type":"token_count","info":null,"rate_limits":{"limit_id":"\#(limit)","primary":\#(primary),"secondary":\#(secondary)}}"#)
    }

    /// Both usual limits, with the short one resetting three hours after the start.
    static func tokens(at seconds: Double, used: Double = 97, weekly: Double = 40) -> String {
        tokens(
            at: seconds,
            primary: window(used: used, minutes: 300, resets: 3 * 3600),
            secondary: window(used: weekly, minutes: 10080, resets: 4 * 24 * 3600)
        )
    }

    static func completed(
        _ turn: String, root: String? = nil, at seconds: Double, error: String? = nil, endedAt: Double? = nil, hasRoot: Bool = true
    ) -> String {
        let rootField = hasRoot ? #""root_turn_id":"\#(root ?? turn)","# : ""
        let problem = error.map { #","error":{"message":"made up","codex_error_info":\#($0)}"# } ?? ""
        return line(seconds, "event_msg", #"{"type":"task_complete",\#(rootField)"turn_id":"\#(turn)","last_agent_message":null\#(problem),"completed_at":\#(unix(endedAt ?? seconds))}"#)
    }

    static func outOfQuota(_ turn: String, root: String? = nil, at seconds: Double, endedAt: Double? = nil, hasRoot: Bool = true) -> String {
        completed(turn, root: root, at: seconds, error: #""usage_limit_exceeded""#, endedAt: endedAt, hasRoot: hasRoot)
    }

    static func aborted(_ turn: String, at seconds: Double) -> String {
        line(seconds, "event_msg", #"{"type":"turn_aborted","turn_id":"\#(turn)","root_turn_id":"\#(turn)","reason":"interrupted"}"#)
    }

    /// Anything else, with text that looks like the lines we search for.
    static func chatter(at seconds: Double, length: Int = 40) -> String {
        let text = #"\"type\":\"event_msg\",\"payload\":{\"type\":\"task_complete\" "# + String(repeating: "x", count: length)
        return line(seconds, "response_item", #"{"type":"message","role":"assistant","content":[{"type":"output_text","text":"\#(text)"}]}"#)
    }

    /// A whole turn that ends at the quota.
    static func stoppedTurn(_ turn: String, root: String? = nil, from start: Double, to end: Double) -> [String] {
        [started(turn, root: root, at: start), context(turn, at: start), tokens(at: end - 1), outOfQuota(turn, root: root, at: end)]
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}
