import Foundation

/// Where Codex keeps its files. Only ever read.
public struct CodexHome: Sendable {
    public let path: String

    /// `CODEX_HOME` wins, as it does for Codex itself. Links are followed, because changes are reported by real path.
    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let given = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        self.init(path: given ?? NSHomeDirectory() + "/.codex")
    }

    public init(path: String) {
        if let resolved = realpath(path, nil) {
            self.path = String(cString: resolved)
            free(resolved)
        } else {
            self.path = path
        }
    }

    var sessions: String { path + "/sessions" }
    var names: String { path + "/session_index.jsonl" }
}
