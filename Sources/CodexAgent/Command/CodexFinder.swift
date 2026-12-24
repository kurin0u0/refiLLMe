import Foundation
import RefillCore

/// Finds a `codex` that is new enough. Asks again after the desktop app was updated.
public actor CodexFinder {
    public enum Finding: Equatable, Sendable {
        case ready(CodexCommand, CodexVersion)
        /// The newest there is, and still too old.
        case tooOld(CodexVersion)
        /// It is there, but does not even tell its version.
        case unusable
        case missing
    }

    private let apps: @Sendable () async -> [String]
    private let clientVersion: String
    private var known: [String: (stamp: FileStamp, version: CodexVersion)] = [:]
    private var otherTools: [OtherTool] = []

    /// - Parameter apps: Paths of desktop apps that may contain it, the likeliest first.
    public init(clientVersion: String, apps: @escaping @Sendable () async -> [String]) {
        self.clientVersion = clientVersion
        self.apps = apps
    }

    public func find() async -> Finding {
        let paths = CodexCommand.candidates(in: await apps())
        var newest: CodexVersion?
        for path in paths {
            guard let version = await version(of: path) else { continue }
            if version >= .oldestSupported { return .ready(CodexCommand(path: path, clientVersion: clientVersion), version) }
            newest = max(newest ?? version, version)
        }
        if let newest { return .tooOld(newest) }
        return paths.isEmpty ? .missing : .unusable
    }

    /// Whether Codex can be used, and whether something else looks after it as well.
    public func health() async -> AgentHealth {
        let status: AgentHealth.Status = switch await find() {
        case .ready(_, let version): .ready(version: version.description)
        case .tooOld(let version): .tooOld(version: version.description, oldest: CodexVersion.oldestSupported.description)
        case .unusable: .incompatible
        case .missing: .missing
        }
        let look = await OtherTools.look(last: otherTools)
        otherTools = look.tools
        // Two tools at work send twice. That there was none the last time says nothing about now.
        if !look.isComplete, case .ready = status { return AgentHealth(.unchecked, otherTools: otherTools) }
        return AgentHealth(status, otherTools: otherTools)
    }

    public func command() async -> CodexCommand? {
        guard case .ready(let command, _) = await find() else { return nil }
        return command
    }

    private func version(of path: String) async -> CodexVersion? {
        guard let stamp = FileStamp(path: path) else { return nil }
        if let known = known[path], known.stamp == stamp { return known.version }
        // Only an answer is remembered. A command that could not run just now may do so in a minute.
        guard let version = await CodexCommand(path: path).version() else { return nil }
        known[path] = (stamp, version)
        return version
    }
}
