import Foundation
import RefillCore

/// Finds other programs that continue Codex conversations by themselves.
public struct OtherTools: Sendable {
    struct Trace: Sendable {
        var tool: OtherTool
        /// Seen in the command line of a running process. All parts of one entry have to be there.
        var processes: [[String]]
        /// Names of files in `~/Library/LaunchAgents`. What is there runs again after the next login.
        var loginItems: [String] = []
    }

    /// Those from the list in the PRD that look after conversations without being asked for each one.
    /// AI Auto Resume is not here, because it only continues what the user has scheduled by hand.
    static let known: [Trace] = [
        Trace(
            tool: OtherTool(name: "codex_auto_resume.py", exit: .command("python3 ~/.codex/auto-resume/codex_auto_resume.py uninstall")),
            processes: [["/codex_auto_resume.py run"]], loginItems: ["local.codex-auto-resume"]
        ),
        Trace(
            tool: OtherTool(name: "Codex Reset", exit: .menuBar),
            processes: [["/CodexReset.app/Contents/MacOS/"], ["/Codex Reset.app/Contents/MacOS/"]], loginItems: ["com.codexreset.CodexReset"]
        ),
        Trace(tool: OtherTool(name: "Codex Resumer", exit: .menuBar), processes: [["/Codex Resumer.app/Contents/MacOS/"]]),
        Trace(
            tool: OtherTool(name: "Codex Limit Companion", exit: .menuBar),
            processes: [["/CodexLimitCompanion.app/Contents/MacOS/"], ["/Codex Limit Companion.app/Contents/MacOS/"]]
        ),
        Trace(
            tool: OtherTool(name: "unsnooze", exit: .command("unsnooze uninstall")),
            processes: [["/unsnooze", " daemon"]], loginItems: ["com.unsnooze.daemon"]
        ),
        Trace(
            tool: OtherTool(name: "agent-auto-resume", exit: .command(
                "aar daemon stop; aar unintegrate codex; rm -f ~/Library/LaunchAgents/com.user.agent-auto-resume.plist"
            )),
            processes: [["/agent-auto-resume/", " daemon run"], ["/aar daemon run"]], loginItems: ["com.user.agent-auto-resume"]
        ),
    ]

    static func found(processes: [String], loginItems: Set<String>) -> [OtherTool] {
        known.filter { trace in
            !loginItems.isDisjoint(with: trace.loginItems)
                || processes.contains { line in trace.processes.contains { $0.allSatisfy(line.contains) } }
        }.map(\.tool)
    }

    /// Those on this Mac. Looks at the list of processes and the names of the login items, nothing else.
    public static func look(home: String = NSHomeDirectory()) async -> [OtherTool] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: home + "/Library/LaunchAgents")) ?? []
        let loginItems = Set(files.filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(".plist".count)) })
        var processes: [String] = []
        if case .ended(0, let output, _) = await Command.run("/bin/ps", ["-axww", "-o", "command="], limit: .seconds(10)) {
            processes = output.split(separator: "\n").map(String.init)
        }
        return found(processes: processes, loginItems: loginItems)
    }
}
