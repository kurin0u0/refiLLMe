import Testing
@testable import RefillCore

@Suite struct AgentHealthTests {
    private let menuBarTool = OtherTool(name: "One", exit: .menuBar)
    private let commandTool = OtherTool(name: "Two", exit: .command("two stop"))

    @Test("2.3: nothing is sent while another tool is at work and the user has not chosen")
    func otherTool() {
        let health = AgentHealth(.ready(version: "1"), otherTools: [menuBarTool, commandTool])
        var settings = Settings()
        #expect(health.block(.codex, settings) == .otherTool("One"))
        settings.harmlessTools = ["One"]
        #expect(health.block(.codex, settings) == .otherTool("Two"))
        settings.harmlessTools = ["One", "Two"]
        #expect(health.block(.codex, settings) == nil)
    }

    @Test("2.1: that the known one does no harm says nothing about others")
    func unchecked() {
        let health = AgentHealth(.unchecked, otherTools: [menuBarTool])
        var settings = Settings()
        #expect(health.block(.codex, settings) == .otherTool("One"))
        settings.harmlessTools = ["One"]
        #expect(health.block(.codex, settings) == .unchecked)
        settings.unmanaged = [.codex]
        #expect(health.block(.codex, settings) == nil)
    }

    @Test("2.2: leaving one agent to another tool is a choice for this agent only")
    func unmanaged() {
        let health = AgentHealth(.ready(version: "1"), otherTools: [menuBarTool])
        var settings = Settings()
        settings.unmanaged = [.codex]
        #expect(health.block(.codex, settings) == nil)
        #expect(health.undecidedTools(.codex, settings).isEmpty)
        #expect(health.block(.antigravity, settings) == .otherTool("One"))
    }

    @Test("Once the other tool is gone, nothing stands in the way", arguments: [
        (.ready(version: "1"), nil), (.missing, .missing), (.tooOld(version: "1", oldest: "2"), .tooOld), (.incompatible, .incompatible),
        (.unchecked, .unchecked),
    ] as [(AgentHealth.Status, Block?)])
    func status(status: AgentHealth.Status, block: Block?) {
        #expect(AgentHealth(status).block(.codex, Settings()) == block)
    }
}
