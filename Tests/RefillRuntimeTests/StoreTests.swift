import Foundation
import RefillCore
import Testing
@testable import RefillRuntime

/// A folder that disappears after the test.
final class TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("refillme-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

@Suite struct StoreTests {
    private let folder: TemporaryFolder
    private let store: Store
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        folder = try TemporaryFolder()
        store = try Store(folder: folder.url.appendingPathComponent("refiLLMe"))
    }

    private var stateFile: URL { store.folder.appendingPathComponent("state.json") }

    private func sampleState() -> State {
        var state = State()
        let stop = QuotaStop(
            id: StopID(agent: .codex, turn: "t1"), conversation: "c1", title: "重构登录页", stoppedAt: now,
            window: .fiveHour, resetsAt: now + 3600, access: .full
        )
        state.records = [Record(stop: stop, phase: .sending, since: now, due: now + 180)]
        state.chains = ["c1": Chain(startedTurn: "t0", continuedAt: now, inARow: 2)]
        return state
    }

    @Test func startsEmpty() throws {
        let contents = try store.load(now: now)
        #expect(contents.state == State())
        #expect(contents.settings == Settings())
        #expect(!contents.stateWasBroken)
    }

    @Test func savesAndLoads() throws {
        var settings = Settings()
        settings.fullAccess = .continueToo
        settings.firstLaunch = now
        try store.save(sampleState())
        try store.save(settings)
        let contents = try store.load(now: now)
        #expect(contents.state == sampleState())
        #expect(contents.settings == settings)
    }

    @Test func leavesNoTemporaryFiles() throws {
        for _ in 0..<5 { try store.save(sampleState()) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.folder.path) == ["state.json"])
    }

    @Test func onlyTheUserCanReadIt() throws {
        try store.save(sampleState())
        let mode = try FileManager.default.attributesOfItem(atPath: stateFile.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    @Test("A broken list is put aside, and older stops are then only shown")
    func brokenState() throws {
        var settings = Settings()
        settings.firstLaunch = now - 86400
        try store.save(settings)
        try Data("{ \"version\": 1, \"records\": [".utf8).write(to: stateFile)
        let contents = try store.load(now: now)
        #expect(contents.stateWasBroken)
        #expect(contents.state == State())
        #expect(contents.settings.firstLaunch == now)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.folder.path)
        #expect(names.contains("state.broken-1800000000.json"))

        // Quitting right away does not bring the old date back.
        let again = try store.load(now: now + 60)
        #expect(!again.stateWasBroken)
        #expect(again.settings.firstLaunch == now)
    }

    @Test("Files from a newer version are not touched")
    func newerVersion() throws {
        let newer = Data("{ \"version\": 2, \"surprise\": true }".utf8)
        try newer.write(to: stateFile)
        #expect(throws: Store.Trouble.tooNew(file: "state.json")) { try store.load(now: now) }
        #expect(try Data(contentsOf: stateFile) == newer)
    }

    @Test("Settings saved by an older version keep their values and get the new defaults")
    func olderSettings() throws {
        try Data("{ \"version\": 1, \"maxInARow\": 3 }".utf8).write(to: store.folder.appendingPathComponent("settings.json"))
        let settings = try store.load(now: now).settings
        #expect(settings.maxInARow == 3)
        #expect(settings.maxHoursLate == 24)
        #expect(settings.fullAccess == .undecided)
    }

    @Test func onlyOneCopyRuns() throws {
        var first: StoreLock? = try store.lock()
        #expect(first != nil)
        #expect(throws: Store.Trouble.inUse) { try store.lock() }
        first = nil
        _ = try store.lock()
    }
}
