import Foundation

/// The first line of a log: which conversation it is and where it came from.
struct SessionHead: Equatable, Sendable {
    enum Origin: Equatable, Sendable {
        case desktop
        /// Created by a program this version leaves alone, such as the command line or an editor.
        case other
        case unknown
    }

    var id: String
    var createdAt: Date
    var folder: String?
    /// The version of Codex that began the log.
    var version: String?
    var origin: Origin
    /// Set for subtasks.
    var parent: String?
    /// The main conversation of a subtask, if the log names it.
    var family: String?
    /// A subtask nobody can be found for, for example one that Codex runs for itself.
    var isHelper: Bool

    static let desktopOriginators: Set<String> = ["Codex Desktop", "codex_work_desktop"]
    static let otherOriginators: Set<String> = [
        "codex_exec", "codex_cli_rs", "codex-tui", "codex_vscode", "codex_sdk_ts", "codex_sdk_py",
    ]

    init?(line: Data) {
        guard let decoded = try? JSONDecoder().decode(MetaLine.self, from: line), decoded.type == "session_meta" else { return nil }
        let meta = decoded.payload
        guard let created = LogParser.date(meta.timestamp) else { return nil }
        id = meta.id
        createdAt = created
        folder = meta.cwd
        version = meta.cli_version

        switch meta.source {
        case .subagent(let spawnedBy):
            parent = spawnedBy ?? meta.parent_thread_id
            family = meta.session_id == meta.id ? nil : meta.session_id
            isHelper = parent == nil && family == nil
        case .word, .custom, nil:
            parent = nil
            family = nil
            isHelper = false
        }

        if case .word(let source) = meta.source, source == "exec" || source == "cli" {
            origin = .other
        } else if meta.thread_source != nil, meta.thread_source != "user" {
            // Neither started by the user nor a subtask: something new.
            origin = .unknown
        } else if let originator = meta.originator, Self.desktopOriginators.contains(originator) {
            origin = .desktop
        } else if let originator = meta.originator, Self.otherOriginators.contains(originator) {
            origin = .other
        } else {
            origin = .unknown
        }
    }

    private struct MetaLine: Decodable {
        var type: String
        var payload: Meta
    }

    private struct Meta: Decodable {
        var id: String
        var session_id: String?
        var timestamp: String
        var cwd: String?
        var cli_version: String?
        var originator: String?
        var source: Source?
        var thread_source: String?
        var parent_thread_id: String?
    }

    private enum Source: Decodable {
        case word(String)
        case subagent(spawnedBy: String?)
        case custom

        private struct Spawn: Decodable {
            struct Details: Decodable { var parent_thread_id: String? }
            var thread_spawn: Details?
        }

        private enum CodingKeys: String, CodingKey { case subagent }

        init(from decoder: any Decoder) throws {
            if let word = try? decoder.singleValueContainer().decode(String.self) {
                self = .word(word)
            } else if let values = try? decoder.container(keyedBy: CodingKeys.self), values.contains(.subagent) {
                self = .subagent(spawnedBy: (try? values.decode(Spawn.self, forKey: .subagent))?.thread_spawn?.parent_thread_id)
            } else {
                self = .custom
            }
        }
    }
}
