import Testing
import Foundation
import RefillCore
import RefillRuntime
@testable import RefillPanel

/// A Wednesday, 12:00 in Shanghai.
let noon = Date(timeIntervalSince1970: 1_799_812_800)

enum Language: String, CaseIterable, CustomTestStringConvertible {
    case english = "en"
    case chinese = "zh-Hans"

    var testDescription: String { rawValue }

    private var file: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/\(rawValue).lproj/Localizable.strings")
    }

    func strings() throws -> [String: String] {
        try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: String] ?? [:]
    }

    var texts: Texts {
        Texts(file: file, locale: Locale(identifier: self == .english ? "en_US" : "zh_Hans_CN"), timeZone: TimeZone(identifier: "Asia/Shanghai")!)
    }
}

extension Record {
    static func sample(
        _ turn: String, _ phase: Phase, title: String = "Tidy the garden", reason: Reason? = nil, window: QuotaWindow = .fiveHour,
        resetsIn: TimeInterval = 3600, access: Access = .limited, change: (inout Record) -> Void = { _ in }
    ) -> Record {
        let stop = QuotaStop(
            id: StopID(agent: .codex, turn: turn), conversation: "c-" + turn, title: title, stoppedAt: noon - 600,
            window: window, resetsAt: noon + resetsIn, access: access
        )
        var record = Record(stop: stop, phase: phase, since: noon - 600, due: phase == .waiting ? stop.resetsAt + 60 : noon + 20, reason: reason)
        change(&record)
        return record
    }
}

func snapshot(_ records: [Record], hold: Hold? = nil, isSaved: Bool = true, change: (inout Settings) -> Void = { _ in }) -> Runner.Snapshot {
    var state = State()
    state.records = records
    state.isPaused = hold == .paused
    var settings = Settings()
    settings.setUpAt = noon - 86400
    change(&settings)
    return Runner.Snapshot(
        state: state, settings: settings, holds: hold.map { [.codex: $0] } ?? [:], isWaiting: !records.isEmpty, isSaved: isSaved
    )
}
