import Foundation
import RefillCore
import Testing
@testable import CodexAgent

@Suite struct OtherToolsTests {
    @Test("2.1: found by what is running", arguments: [
        ("/usr/bin/python3 /somewhere/.codex/auto-resume/codex_auto_resume.py run", "codex_auto_resume.py"),
        ("/Applications/CodexReset.app/Contents/MacOS/CodexReset", "Codex Reset"),
        ("/Applications/Codex Resumer.app/Contents/MacOS/CodexResumer", "Codex Resumer"),
        ("/Applications/CodexLimitCompanion.app/Contents/MacOS/CodexLimitCompanion", "Codex Limit Companion"),
        ("/opt/homebrew/bin/node /opt/homebrew/lib/node_modules/unsnooze/bin/unsnooze.js daemon", "unsnooze"),
        ("node /opt/homebrew/bin/aar daemon run", "agent-auto-resume"),
        ("/usr/local/bin/node /usr/local/lib/node_modules/agent-auto-resume/dist/cli.js daemon run --tmux", "agent-auto-resume"),
    ])
    func running(line: String, name: String) {
        #expect(OtherTools.found(processes: ["/sbin/launchd", line], loginItems: []).map(\.name) == [name])
    }

    @Test("Looking at such a file, or using the tool by hand, is not the same as running it", arguments: [
        "vim /somewhere/.codex/auto-resume/codex_auto_resume.py", "python3 /somewhere/codex_auto_resume.py status",
        "node /opt/homebrew/lib/node_modules/unsnooze/bin/unsnooze.js status", "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT",
        "tail -f /tmp/daemon run.log",
    ])
    func notRunning(line: String) {
        #expect(OtherTools.found(processes: [line], loginItems: ["com.example.other"]).isEmpty)
    }

    @Test("2.1: found by what will start at the next login")
    func loginItems() {
        for trace in OtherTools.known where !trace.loginItems.isEmpty {
            #expect(OtherTools.found(processes: [], loginItems: Set(trace.loginItems)) == [trace.tool])
        }
    }

    @Test("Each is listed once")
    func once() {
        let found = OtherTools.found(processes: ["/x/codex_auto_resume.py run", "/y/codex_auto_resume.py run"], loginItems: ["local.codex-auto-resume"])
        #expect(found.count == 1)
    }

    @Test("Looks at this machine without changing anything")
    func look() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("refillme-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(await OtherTools.look(home: home.path) == OtherTools.Look(tools: []))
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try Data().write(to: agents.appendingPathComponent("com.unsnooze.daemon.plist"))
        let found = await OtherTools.look(home: home.path)
        #expect(found.tools.map(\.name) == ["unsnooze"])
        #expect(found.isComplete)
        // Known without the list of processes, though there may be others.
        #expect(await OtherTools.look(home: home.path) { nil } == OtherTools.Look(tools: found.tools, isComplete: false))
    }

    @Test("2.1: what was at work stays at work until the list of processes says otherwise, and there may be more")
    func remembers() async throws {
        let nowhere = "/nonexistent-\(UUID().uuidString)"
        let found = await OtherTools.look(home: nowhere) { ["/x/codex_auto_resume.py run"] }
        #expect(found.tools.map(\.name) == ["codex_auto_resume.py"])
        #expect(await OtherTools.look(home: nowhere, last: found.tools) { nil } == OtherTools.Look(tools: found.tools, isComplete: false))
        #expect(await OtherTools.look(home: nowhere, last: found.tools) { [] } == OtherTools.Look(tools: []))
        // None the last time is not the same as none now.
        #expect(await OtherTools.look(home: nowhere) { nil } == OtherTools.Look(tools: [], isComplete: false))
    }

    /// What a look comes to, one after the other, and what was known before each.
    private actor Looks {
        private var results: [OtherTools.Look]
        private(set) var before: [[OtherTool]] = []

        init(_ results: [OtherTools.Look]) { self.results = results }

        func next(_ last: [OtherTool]) -> OtherTools.Look {
            before.append(last)
            return results.removeFirst()
        }
    }

    @Test("2.1: as long as nobody can tell, a Codex that works is not ready, whatever was found before")
    func unchecked() async throws {
        let (sessions, fake) = (try FakeSessions(), try FakeCodex(answers: Usual.answers()))
        let tool = OtherTool(name: "unsnooze", exit: .menuBar)
        let looks = Looks([
            .init(tools: [], isComplete: false), .init(tools: []), .init(tools: [], isComplete: false),
            .init(tools: [tool]), .init(tools: [tool], isComplete: false),
        ])
        let finder = CodexFinder(clientVersion: "1", home: sessions.home, apps: { [folder = fake.folder] in [folder] }) { await looks.next($0) }
        #expect(await finder.health() == AgentHealth(.unchecked))
        #expect(await finder.health() == AgentHealth(.ready(version: "0.180.0")))
        #expect(await finder.health() == AgentHealth(.unchecked))
        #expect(await finder.health() == AgentHealth(.ready(version: "0.180.0"), otherTools: [tool]))
        #expect(await finder.health() == AgentHealth(.unchecked, otherTools: [tool]))
        #expect(await looks.before == [[], [], [], [], [tool]])

        // Without a Codex that is what has to be said.
        let nothing = CodexFinder(clientVersion: "1", home: sessions.home, apps: { [] }) { _ in .init(tools: [], isComplete: false) }
        #expect(await nothing.health() == AgentHealth(.missing))
    }
}
