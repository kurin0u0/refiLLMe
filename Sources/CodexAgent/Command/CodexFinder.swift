import Foundation
import RefillCore

/// Finds a `codex` that is new enough and still works the way we know. Looks again after the desktop app was updated.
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
    private let home: CodexHome
    private let clientVersion: String
    private let report: @Sendable (String) -> Void
    private var known: [String: (stamp: FileStamp, version: CodexVersion)] = [:]
    private var otherTools: [OtherTool] = []
    private let lookForOthers: @Sendable (_ last: [OtherTool]) async -> OtherTools.Look

    /// What the self-check has found out about a command.
    private struct Trial {
        var stamp: FileStamp
        /// By which version the log was written that we have tried our reading on.
        var writer: String?
        var isBroken: Bool
    }

    private var trials: [String: Trial] = [:]

    /// - Parameters:
    ///   - apps: Paths of desktop apps that may contain it, the likeliest first.
    ///   - report: Told what the self-check says.
    public init(
        clientVersion: String, home: CodexHome, apps: @escaping @Sendable () async -> [String],
        report: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.init(clientVersion: clientVersion, home: home, apps: apps, report: report) { await OtherTools.look(last: $0) }
    }

    init(
        clientVersion: String, home: CodexHome, apps: @escaping @Sendable () async -> [String],
        report: @escaping @Sendable (String) -> Void = { _ in },
        lookForOthers: @escaping @Sendable (_ last: [OtherTool]) async -> OtherTools.Look
    ) {
        self.clientVersion = clientVersion
        self.home = home
        self.apps = apps
        self.report = report
        self.lookForOthers = lookForOthers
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
        case .ready(let command, let version): await works(command, version) ? .ready(version: version.description) : .incompatible
        case .tooOld(let version): .tooOld(version: version.description, oldest: CodexVersion.oldestSupported.description)
        case .unusable: .incompatible
        case .missing: .missing
        }
        let look = await lookForOthers(otherTools)
        otherTools = look.tools
        // Two tools at work send twice. That there was none the last time says nothing about now.
        if !look.isComplete, case .ready = status { return AgentHealth(.unchecked, otherTools: otherTools) }
        return AgentHealth(status, otherTools: otherTools)
    }

    /// Nil as well when it no longer works the way we know. After an update that is found out first.
    public func command() async -> CodexCommand? {
        guard case .ready(let command, let version) = await find() else { return nil }
        if let trial = trials[command.path], trial.stamp == FileStamp(path: command.path) { return trial.isBroken ? nil : command }
        return await works(command, version) ? command : nil
    }

    /// Runs the self-check, unless it has passed before and nothing has changed since.
    private func works(_ command: CodexCommand, _ version: CodexVersion) async -> Bool {
        guard let stamp = FileStamp(path: command.path) else { return false }
        let last = trials[command.path].flatMap { $0.stamp == stamp ? $0 : nil }
        let sample = SelfCheck.Sample(home: home, version: version, now: Date())
        // A log that does not even tell who has written it may be the first in a new form. Without any, there is nothing to try.
        let isNew = sample.map { $0.writer == nil || $0.writer != last?.writer } ?? false
        if let last, !last.isBroken, !isNew { return true }
        let verdict = await SelfCheck.run(command, sample: sample)
        switch verdict {
        case .fine:
            report("Codex \(version) works, logs by \(sample?.writer ?? "nobody")")
            // A log without a turn has shown nothing yet.
            if sample?.isUnderstood != false { trials[command.path] = Trial(stamp: stamp, writer: sample?.writer, isBroken: false) }
            return true
        case .broken(let reason):
            report("Codex \(version) has changed: \(reason)")
            trials[command.path] = Trial(stamp: stamp, writer: sample?.writer, isBroken: true)
            return false
        case .unsure(let reason):
            report("Codex \(version) could not be checked: \(reason)")
            return last?.isBroken != true
        }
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
