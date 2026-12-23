import Foundation
@testable import RefillCore

/// An engine with a clock the test turns by hand.
struct Bench {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    var engine: Engine
    var now = Bench.start
    /// Everything the engine asked for, oldest first.
    var log: [Effect] = []

    init(_ change: (inout Settings) -> Void = { _ in }) {
        var settings = Settings()
        settings.firstLaunch = Bench.start - 30 * 86400
        change(&settings)
        engine = Engine(settings: settings)
    }

    @discardableResult
    mutating func on(_ event: Event) -> [Effect] {
        let effects = engine.handle(event, now: now)
        log += effects
        return effects
    }

    /// Lets time pass, ticking whenever the engine asked for it.
    @discardableResult
    mutating func wait(_ seconds: TimeInterval) -> [Effect] {
        let end = now + seconds
        var effects: [Effect] = []
        while let due = engine.nextDue(), due <= end {
            now = max(now, due)
            let before = engine.state
            effects += on(.tick)
            if engine.state == before { break }
        }
        now = end
        return effects + on(.tick)
    }

    /// From waiting to the point where the message goes out.
    @discardableResult
    mutating func reachSending(_ id: StopID) -> [Effect] {
        if let due = engine.record(id)?.due, due > now { wait(due.timeIntervalSince(now)) }
        on(.quota(.codex, .available))
        return on(.movedOn(id, .no))
    }

    func phase(_ id: StopID) -> Phase? { engine.record(id)?.phase }
    func reason(_ id: StopID) -> Reason? { engine.record(id)?.reason }
    func outcome(_ id: StopID) -> Outcome? { engine.record(id)?.outcome }

    func sends(_ id: StopID) -> Int {
        log.count { if case .send(id, _) = $0 { true } else { false } }
    }

    var notices: [Notice.Kind] {
        log.compactMap { if case .notify(let notice) = $0 { notice.kind } else { nil } }
    }
}

extension StopID {
    static func turn(_ name: String) -> StopID { StopID(agent: .codex, turn: name) }
}

extension QuotaStop {
    /// Stopped at the start of the test, back in an hour.
    static func sample(
        _ turn: String = "t1",
        in conversation: String = "c1",
        at stoppedAt: Date = Bench.start,
        window: QuotaWindow = .fiveHour,
        resetsIn: TimeInterval = 3600,
        access: Access = .limited,
        originIsKnown: Bool = true
    ) -> QuotaStop {
        QuotaStop(
            id: .turn(turn), conversation: conversation, title: "Title of \(conversation)", stoppedAt: stoppedAt,
            window: window, resetsAt: stoppedAt + resetsIn, access: access, originIsKnown: originIsKnown
        )
    }
}

extension Event {
    static func turn(
        _ id: String, in conversation: String = "c1", at date: Date, by starter: NewTurn.Starter = .queue
    ) -> Event {
        .turnStarted(.codex, conversation: conversation, NewTurn(id: id, startedAt: date, starter: starter))
    }
}
