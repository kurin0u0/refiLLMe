import Foundation
import Testing
@testable import CodexAgent

@Suite struct CodexFinderTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("refillme-apps-\(UUID().uuidString)")

    /// A made-up desktop app whose `codex` says this.
    private func app(_ name: String, says output: String) throws -> String {
        let resources = folder.appendingPathComponent(name + "/Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let command = resources.appendingPathComponent("codex")
        // Written under another name first, so that nobody catches it half done.
        let draft = resources.appendingPathComponent("draft-\(UUID().uuidString)")
        try Data("#!/bin/sh\necho \"\(output)\"\necho run >> \"\(folder.path)/runs\"\n".utf8).write(to: draft)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: draft.path)
        try? FileManager.default.removeItem(at: command)
        try FileManager.default.moveItem(at: draft, to: command)
        return folder.appendingPathComponent(name).path
    }

    private func finder(_ apps: [String], clientVersion: String = "1") -> CodexFinder {
        CodexFinder(clientVersion: clientVersion, apps: { apps })
    }

    private var runs: Int {
        ((try? String(contentsOf: folder.appendingPathComponent("runs"), encoding: .utf8)) ?? "").split(separator: "\n").count
    }

    /// Linux does not run a file that another test's new process still holds open, so it may take a few tries.
    private func find(_ finder: CodexFinder, until isExpected: (CodexFinder.Finding) -> Bool) async throws -> CodexFinder.Finding {
        for _ in 0..<50 {
            let finding = await finder.find()
            if isExpected(finding) { return finding }
            try await Task.sleep(for: .milliseconds(20))
        }
        return await finder.find()
    }

    @Test("1.1: missing, too old, unusable, or ready")
    func findings() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await finder([]).find() == .missing)
        #expect(await finder([folder.path + "/None.app"]).find() == .missing)

        let old = try app("Old.app", says: "codex-cli 0.120.3")
        let older = try app("Older.app", says: "codex-cli 0.99.0")
        let tooOld = CodexFinder.Finding.tooOld(CodexVersion(major: 0, minor: 120, patch: 3))
        let first = try await find(finder([older, old])) { $0 == tooOld }
        #expect(first == tooOld)

        let silent = try app("Silent.app", says: "hello")
        #expect(await finder([silent]).find() == .unusable)

        // The first that is new enough, even when others come before it.
        let new = try app("New.app", says: "codex-cli 0.180.0-alpha.5")
        let finding = try await find(finder([old, silent, new], clientVersion: "7")) { if case .ready = $0 { true } else { false } }
        guard case .ready(let command, let version) = finding else { throw Failure.notReady }
        #expect(command.path == new + "/Contents/Resources/codex")
        #expect(command.clientVersion == "7")
        #expect(version.description == "0.180.0-alpha.5")
    }

    @Test("The version is asked once, and again after an update")
    func remembers() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = try app("Codex.app", says: "codex-cli 0.150.0")
        let finder = finder([path])
        let first = CodexFinder.Finding.ready(
            CodexCommand(path: path + "/Contents/Resources/codex", clientVersion: "1"), CodexVersion(major: 0, minor: 150, patch: 0)
        )
        let found = try await find(finder) { $0 == first }
        #expect(found == first)
        let count = runs
        #expect(await finder.find() == first)
        #expect(await finder.command() != nil)
        #expect(runs == count)

        _ = try app("Codex.app", says: "codex-cli 0.151.0 (made up)")
        let second = CodexFinder.Finding.ready(
            CodexCommand(path: path + "/Contents/Resources/codex", clientVersion: "1"), CodexVersion(major: 0, minor: 151, patch: 0)
        )
        let updated = try await find(finder) { $0 == second }
        #expect(updated == second)
    }

    private enum Failure: Error { case notReady }
}
