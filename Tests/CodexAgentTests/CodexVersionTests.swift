import Testing
@testable import CodexAgent

@Suite struct CodexVersionTests {
    @Test(arguments: [
        ("codex-cli 0.180.0", "0.180.0"),
        ("codex-cli 0.180.0-alpha.5\n", "0.180.0-alpha.5"),
        ("warning: something\ncodex-cli 1.2.3", "1.2.3"),
    ])
    func readsVersionOutput(output: String, expected: String) {
        #expect(CodexVersion(output: output)?.description == expected)
    }

    @Test(arguments: ["", "codex-cli", "codex-cli 0.180", "codex-cli a.b.c"])
    func rejectsOtherOutput(output: String) {
        #expect(CodexVersion(output: output) == nil)
    }

    @Test func comparesNumbersNotText() throws {
        let old = try #require(CodexVersion(output: "codex-cli 0.99.0"))
        let new = try #require(CodexVersion(output: "codex-cli 0.149.0-alpha.1"))
        #expect(old < CodexVersion.oldestSupported)
        #expect(new >= CodexVersion.oldestSupported)
    }
}
