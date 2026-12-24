import Foundation
import Testing
@testable import RefillCore

/// The files on disk outlive the version that wrote them.
@Suite struct SavedFormTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func afterSaving<Value: Codable>(_ value: Value) throws -> Value {
        try JSONDecoder().decode(Value.self, from: JSONEncoder().encode(value))
    }

    /// Fields that have the same value in both. A new field has to be added to the samples below, or it shows up here.
    private func untouched<Value>(_ sample: Value, _ plain: Value) -> [String] {
        zip(Mirror(reflecting: sample).children, Mirror(reflecting: plain).children)
            .filter { String(describing: $0.value) == String(describing: $1.value) }
            .compactMap(\.0.label)
    }

    @Test("Every field of the list comes back")
    func state() throws {
        let plain = Record(stop: .sample(), phase: .waiting, since: date)
        var record = Record(stop: .sample("t9", in: "c9", window: .weekly, access: .full, originIsKnown: false), phase: .attention, since: date + 1)
        record.due = date
        record.reason = .mayStillRun
        record.outcome = .continuedByUser
        record.isApproved = true
        record.attempts = 2
        record.mayRetry = false
        record.certainAt = date
        record.queueItem = "q1"
        record.wakes = 1
        record.failedAsks = 3
        record.cancellation = .hold
        record.isDismissed = true
        record.newTurn = NewTurn(id: "t2", startedAt: date, starter: .user)
        #expect(untouched(record, plain) == [])

        let chain = Chain(startedTurn: "t2", continuedAt: date, inARow: 4, turnedAway: 2, isRunning: true)
        #expect(untouched(chain, Chain(startedTurn: "", continuedAt: date + 1)) == [])

        var state = State()
        state.isPaused = true
        state.records = [record]
        state.chains = ["c9": chain]
        state.tests = ["c8": TestMessage(agent: .antigravity, sentAt: date)]
        #expect(untouched(state, State()) == ["version"])
        #expect(try afterSaving(state) == state)
    }

    @Test("Every setting comes back")
    func settings() throws {
        var settings = Settings()
        settings.fullAccess = .continueToo
        settings.continuesAfterWeekly = true
        settings.maxInARow = 3
        settings.maxHoursLate = 48
        settings.notifiesWaiting = false
        settings.notifiesContinued = false
        settings.notifiesAttention = false
        settings.unmanaged = [.codex]
        settings.harmlessTools = ["Other"]
        settings.showsCharacters = false
        settings.setUpAt = date
        #expect(untouched(settings, Settings()) == ["version"])
        #expect(try afterSaving(settings) == settings)
    }

    @Test("A list from the first version, which knew fewer fields")
    func olderList() throws {
        let json = """
        {
          "version": 1,
          "records": [{
            "stop": {
              "id": { "agent": "codex", "turn": "t1" }, "conversation": "c1", "title": "Tidy the garden", "stoppedAt": 100,
              "window": "fiveHour", "resetsAt": 3700, "resetIsEstimate": false, "access": "limited", "originIsKnown": true
            },
            "phase": "waiting", "since": 100, "due": 3760
          }],
          "chains": { "c1": { "startedTurn": "t0", "continuedAt": 50 } }
        }
        """
        let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))
        #expect(state.records.map(\.due) == [Date(timeIntervalSinceReferenceDate: 3760)])
        #expect(state.records[0].mayRetry)
        #expect(!state.records[0].isDismissed)
        #expect(state.chains["c1"]?.inARow == 1)
    }
}
