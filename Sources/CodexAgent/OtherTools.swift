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

    /// What came of one look.
    struct Look: Equatable, Sendable {
        /// Those known to be there.
        var tools: [OtherTool]
        /// False when the list of processes could not be read, so there may be more.
        var isComplete = true
    }

    /// Looks at the list of processes and the names of the login items, nothing else.
    /// - Parameters:
    ///   - last: What was found the last time. Still counts when the list of processes cannot be read.
    ///   - processes: The command lines, or nil when nobody knows.
    static func look(
        home: String = NSHomeDirectory(), last: [OtherTool] = [], processes: () async -> [String]? = runningProcesses
    ) async -> Look {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: home + "/Library/LaunchAgents")) ?? []
        let loginItems = Set(files.filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(".plist".count)) })
        if let processes = await processes() { return Look(tools: found(processes: processes, loginItems: loginItems)) }
        let certain = found(processes: [], loginItems: loginItems)
        return Look(tools: certain + last.filter { !certain.contains($0) }, isComplete: false)
    }

    private static func runningProcesses() async -> [String]? {
        // Some command lines are very long. A list that has been cut off says nothing about the rest.
        let most = 1 << 24
        // The Mac may fall asleep in between, and then the first attempt is out of time when it wakes up.
        for _ in 1...2 {
            if case .ended(0, let output, _) = await Command.run("/bin/ps", ["-axww", "-o", "command="], limit: .seconds(10), most: most),
               output.utf8.count < most {
                return output.split(separator: "\n").map(String.init)
            }
        }
        return nil
    }
}
