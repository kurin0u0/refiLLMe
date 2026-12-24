import Foundation
@testable import RefillCore

/// An engine with a clock the test turns by hand.
struct Bench {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    var engine: Engine
    var now = Bench.start
    /// Everything the engine asked for, oldest first.
    var log: [Step] = []
    /// The number of the last question about each stop.
    var numbers: [StopID: Int] = [:]

    init(_ change: (inout Settings) -> Void = { _ in }) {
        var settings = Settings()
        settings.setUpAt = Bench.start - 30 * 86400
        change(&settings)
        engine = Engine(settings: settings)
    }

    @discardableResult
    mutating func on(_ event: Event) -> [Step] {
        let steps = engine.handle(event, now: now).map { effect in
            if case .ask(let question) = effect { numbers[question.stop] = question.number }
            return Step(effect)
        }
        log += steps
        return steps
    }

    /// The Mac has changed, and the next look at the clock notices.
    @discardableResult
    mutating func on(_ surroundings: Surroundings) -> [Step] {
        engine.surroundings = surroundings
        return on(.tick)
    }

    /// Answers the last question. Without one, the engine gets a number it does not know.
    @discardableResult
    mutating func on(_ reply: Reply) -> [Step] {
        switch reply {
        case .quota(let agent, let answer):
            let asking = engine.state.records.first { $0.id.agent == agent && $0.phase == .askingQuota }
            return on(.answer(asking.flatMap { numbers[$0.id] } ?? 0, .quota(answer)))
        case .movedOn(let id, let answer): return on(.answer(numbers[id] ?? 0, .movedOn(answer)))
        case .sent(let id, let result): return on(.answer(numbers[id] ?? 0, .sent(result)))
        case .looked(let id, let answer): return on(.answer(numbers[id] ?? 0, .looked(answer)))
        case .withdrawn(let id, let result): return on(.answer(numbers[id] ?? 0, .withdrawn(result)))
        }
    }

    /// Lets time pass, ticking whenever the engine asked for it.
    @discardableResult
    mutating func wait(_ seconds: TimeInterval) -> [Step] {
        let end = now + seconds
        var steps: [Step] = []
        while let due = engine.nextDue(), due <= end {
            now = max(now, due)
            let before = engine.state
            steps += on(.tick)
            if engine.state == before { break }
        }
        now = end
        return steps + on(.tick)
    }

    /// From waiting to the point where the message goes out.
    @discardableResult
    mutating func reachSending(_ id: StopID) -> [Step] {
        if let due = engine.record(id)?.due, due > now { wait(due.timeIntervalSince(now)) }
        on(.quota(.codex, .available))
        return on(.movedOn(id, .no))
    }

    /// The message for this stop starts a turn: Codex says a queued message did, and ours has left the queue.
    @discardableResult
    mutating func continues(_ id: StopID, with turn: String, in conversation: String = "c1") -> [Step] {
        on(.turn(turn, in: conversation, at: now)) + on(.looked(id, .missing))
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

/// An effect without the number of its question.
enum Step: Equatable {
    case askQuota(Agent)
    case askMovedOn(StopID, conversation: String, since: Date)
    case send(StopID, conversation: String)
    case look(StopID, conversation: String)
    case withdraw(StopID, conversation: String, item: String?)
    case wake(StopID, conversation: String, quietly: Bool)
    case notify(Notice)

    init(_ effect: Effect) {
        switch effect {
        case .wake(let id, let conversation, let quietly):
            self = .wake(id, conversation: conversation, quietly: quietly)
        case .notify(let notice):
            self = .notify(notice)
        case .ask(let question):
            self = switch question.kind {
            case .quota: .askQuota(question.stop.agent)
            case .movedOn(let since): .askMovedOn(question.stop, conversation: question.conversation, since: since)
            case .send: .send(question.stop, conversation: question.conversation)
            case .look: .look(question.stop, conversation: question.conversation)
            case .withdraw(let item): .withdraw(question.stop, conversation: question.conversation, item: item)
            }
        }
    }
}

/// The answer to the last question about a stop.
enum Reply {
    case quota(Agent, QuotaAnswer)
    case movedOn(StopID, MovedOnAnswer)
    case sent(StopID, SendResult)
    case looked(StopID, QueueAnswer)
    case withdrawn(StopID, WithdrawResult)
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
