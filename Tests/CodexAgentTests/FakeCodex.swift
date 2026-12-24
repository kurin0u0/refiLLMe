@testable import CodexAgent
import Foundation

/// A made-up `codex`: a small shell script that answers the way each test wants. Gone with the object.
final class FakeCodex: Sendable {
    static let queueHelp = "Usage: codex queue --thread <THREAD> --message <TEXT>"

    /// Also passes for a desktop app that contains the command.
    let folder: String
    var command: CodexCommand { CodexCommand(path: folder + "/codex") }

    /// `queue` runs for `codex queue …`, `answers` maps a part of a request to the answer to it.
    init(queue: String = "exit 0", help: String = FakeCodex.queueHelp, answers: [(String, String)] = [], server: String? = nil) throws {
        folder = NSTemporaryDirectory() + "refillme-codex-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: folder + "/Contents/Resources", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: folder + "/Contents/Resources/codex", withDestinationPath: "../../codex")
        try update(queue: queue, help: help, answers: answers, server: server)
    }

    deinit { try? FileManager.default.removeItem(atPath: folder) }

    /// What an update of the desktop app does.
    func update(queue: String = "exit 0", help: String = FakeCodex.queueHelp, answers: [(String, String)] = [], server: String? = nil) throws {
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
            queue)
              if [ "$2" = --help ]; then echo "\(help)"; exit; fi
              printf '%s\\n' "$@" > "\(folder)/arguments"; \(queue);;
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
