import Foundation

/// The `codex` command that comes with the desktop app.
public struct CodexCommand: Equatable, Sendable {
    public var path: String
    public var environment: [String: String]?
    /// Told to Codex when asking it something.
    public var clientVersion: String

    public init(path: String, environment: [String: String]? = nil, clientVersion: String = "0") {
        self.path = path
        self.environment = environment
        self.clientVersion = clientVersion
    }

    /// Where the desktop app keeps it, newest layout first.
    static let placesInApp = [
        "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "Contents/Resources/codex",
    ]

    public static let usualApps = ["ChatGPT.app", "Codex.app"].flatMap {
        ["/Applications/" + $0, NSHomeDirectory() + "/Applications/" + $0]
    }

    /// Every command found in these apps, in order.
    public static func candidates(in apps: [String]) -> [String] {
        var seen: Set<String> = []
        return apps.flatMap { app in placesInApp.map { app + "/" + $0 } }
            .filter { seen.insert($0).inserted && FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// `nil` when it does not run or says something else than a version.
    public func version() async -> CodexVersion? {
        guard case .ended(0, let output, _) = await Command.run(path, ["--version"], environment: environment, limit: .seconds(20))
        else { return nil }
        return CodexVersion(output: output)
    }
}
