import RefillCore
import Testing
@testable import RefillPanel

@Suite struct AgentContentTests {
    private func content(_ health: AgentHealth, in language: Language = .english, change: (inout Settings) -> Void = { _ in }) -> AgentContent {
        var settings = Settings()
        change(&settings)
        return AgentContent(.codex, health, settings, language.texts)
    }

    @Test("1.1: each state has a word and a light", arguments: [
        (.ready(version: "0.180.0"), "Ready", "Version 0.180.0", .good), (.notSupportedYet, "Not supported yet", nil, .off),
        (.missing, "Not installed", "refiLLMe continues conversations in the ChatGPT desktop app.", .off),
        (.tooOld(version: "0.140.0", oldest: "0.149.0"), "Too old",
         "This is version 0.140.0. refiLLMe needs 0.149.0 or newer, so please update the ChatGPT app.", .bad),
        (.incompatible, "Cannot be used", "It does not answer as expected, so nothing is sent. An update of ChatGPT or refiLLMe may help.", .bad),
        (.unchecked, "Not checked yet",
         "It is not clear whether another tool also continues conversations, so nothing is sent. refiLLMe looks again in a few minutes.", .bad),
    ] as [(AgentHealth.Status, String, String?, AgentContent.Light)])
    func states(status: AgentHealth.Status, word: String, detail: String?, light: AgentContent.Light) {
        let content = content(AgentHealth(status))
        #expect(content.status == word)
        #expect(content.detail == detail)
        #expect(content.light == light)
        #expect(content.canBeTested == (light == .good))
    }

    @Test("2.2: names the other tool and says how to stop it")
    func rivals() {
        let health = AgentHealth(.ready(version: "1"), otherTools: [
            OtherTool(name: "one.py", exit: .command("python3 one.py uninstall")), OtherTool(name: "Two", exit: .menuBar),
        ])
        let content = content(health)
        #expect(content.light == .bad)
        #expect(content.rivals.map(\.title) == ["one.py also continues Codex", "Two also continues Codex"])
        #expect(content.rivals.map(\.command) == ["python3 one.py uninstall", nil])
        // Whether a line in Terminal has worked can be seen. A switch inside another app cannot.
        #expect(content.rivals.map(\.needsWord) == [false, true])
        #expect(!content.canBeTested)
        #expect(self.content(health, in: .chinese).rivals[0].title == "one.py 也在自动继续 Codex")
    }

    @Test("2.2: as long as one is known, nobody asks whether there is any")
    func knownAndUnchecked() {
        let health = AgentHealth(.unchecked, otherTools: [OtherTool(name: "Two", exit: .menuBar)])
        let known = content(health)
        #expect(known.rivals.map(\.name) == ["Two"])
        #expect(known.status == "Another tool is at work")
        #expect(known.detail == nil)
        let harmless = content(health) { $0.harmlessTools = ["Two"] }
        #expect(harmless.harmless == ["Two"])
        #expect(harmless.status == "Not checked yet")
        #expect(harmless.light == .bad)
    }

    @Test("2.2: the choice is kept in sight, so that it can be undone")
    func decided() {
        let health = AgentHealth(.ready(version: "1"), otherTools: [OtherTool(name: "Two", exit: .menuBar)])
        let left = content(health) { $0.unmanaged = [.codex] }
        #expect(left.isLeftToOther)
        #expect(left.rivals.isEmpty)
        #expect(left.status == "Left to another tool")
        #expect(left.light == .off)
        let harmless = content(health) { $0.harmlessTools = ["Two", "Gone"] }
        #expect(harmless.rivals.isEmpty)
        #expect(harmless.harmless == ["Two"])
        #expect(harmless.light == .good)
    }
}
