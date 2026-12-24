import Foundation
import RefillCore

/// Sends one harmless message to a conversation the user has picked, and follows it until the answer is there.
/// Goes the same way as a real one, only without the list. Next to a list it has to go through `Runner.test`.
public struct ConnectionTest: Sendable {
    public enum Step: Int, CaseIterable, Comparable, Sendable {
        case quota
        case send
        case start
        case answer

        public static func < (one: Step, other: Step) -> Bool { one.rawValue < other.rawValue }
    }

    public enum Trouble: Equatable, Sendable {
        /// The conversation waits to be continued, or a message is on its way there.
        case inList
        case exhausted(until: Date)
        case quotaUnreadable
        case conversationUnreadable
        /// The conversation is at work, so the message would have to wait.
        case busy
        /// The user has stopped its last turn. After that Codex leaves the queue alone, so the message would only lie there.
        case interrupted
        /// What an earlier test has sent can still turn up, and then both messages would run.
        case unsettled
        /// The list cannot be saved, so nothing was sent.
        case notSaved
        case notSent
        /// Queued, but nothing came of it. It has been taken back, or not.
        case notStarted(isTakenBack: Bool)
        case failed
        case stoppedByUser
        /// No answer in time. Before the start this means that nothing was sent.
        case tooSlow
        case cancelled
    }

    public enum Progress: Equatable, Sendable {
        case at(Step)
        case passed(after: TimeInterval)
        case stuck(at: Step, Trouble)

        /// The message is not in the queue, and none from an earlier test either.
        var leavesNothing: Bool {
            switch self {
            case .passed: true
            case .at, .stuck(_, .notStarted(isTakenBack: false)): false
            // Nobody has looked into the queue.
            case .stuck(.quota, _), .stuck(.send, .busy), .stuck(.send, .interrupted), .stuck(.send, .conversationUnreadable),
                 .stuck(.send, .notSaved): false
            // It is not there yet.
            case .stuck(.send, .unsettled): false
            case .stuck: true
            }
        }
    }

    /// For everything together. Nothing is sent after the first third, or there would be no time to see what becomes of it.
    public var limit: TimeInterval = 180
    /// Kept free at the end, to take the message back.
    public var reserve: TimeInterval = 15
    public var interval: Duration = .seconds(2)
    /// The same waits as for a real message.
    public var timing = Timing()
    public var now: @Sendable () -> Date = { Date() }

    public init() {}

    /// - Parameters:
    ///   - isWanted: Asked again and again. Once it is not, the message is taken back if it has not begun to run.
    ///   - isSettled: Whether nothing can turn up any more from an earlier test here. Only asked when its message is not in the queue.
    ///   - mayGoOut: Asked right before the message goes out, and not again after that.
    ///   - writeDown: Called before a message can be out. Without a note on disk nothing is sent, or a crash could lead to two.
    ///   - report: Has the last word within the limit. If Codex is still silent by then, what it says later comes after that.
    /// - Returns: The last thing it has reported.
    @discardableResult
    public func run(
        _ message: String, in conversation: String, through agent: any AgentConnector,
        isWanted: @Sendable () async -> Bool = { true }, isSettled: @Sendable () async -> Bool = { true },
        mayGoOut: @Sendable () async -> Bool = { true }, writeDown: @Sendable () async -> Bool = { true },
        report: @escaping @Sendable (Progress) -> Void
    ) async -> Progress {
        let reports = Reports(report)
        let timeout = Task { [limit] in
            try await Task.sleep(for: .seconds(limit))
            reports.timeIsUp()
        }
        defer { timeout.cancel() }
        let end = await run(message, in: conversation, through: agent, isWanted, isSettled, mayGoOut, writeDown, reports)
        reports.add(end)
        return end
    }

    private func run(
        _ message: String, in conversation: String, through agent: any AgentConnector, _ isWanted: @Sendable () async -> Bool,
        _ isSettled: @Sendable () async -> Bool, _ mayGoOut: @Sendable () async -> Bool, _ writeDown: @Sendable () async -> Bool,
        _ reports: Reports
    ) async -> Progress {
        let began = now()
        let lastSend = began + limit / 3
        reports.add(.at(.quota))
        switch await agent.quota() {
        case .available: break
        case .exhausted(_, let resetsAt): return .stuck(at: .quota, .exhausted(until: resetsAt))
        case .unreadable: return .stuck(at: .quota, .quotaUnreadable)
        }

        reports.add(.at(.send))
        let earlier: String?
        switch await agent.lastTurn(of: conversation) {
        case .turn(_, .running): return .stuck(at: .send, .busy)
        case .turn(_, .stopped): return .stuck(at: .send, .interrupted)
        case .turn(let id, _): earlier = id
        case .none: earlier = nil
        case .unreadable: return .stuck(at: .send, .conversationUnreadable)
        }
        // Before anything is written down, so that a test that ends here leaves no note.
        let queued = await agent.findQueued(in: conversation)
        if case .unreadable = queued { return .stuck(at: .send, .conversationUnreadable) }
        var item = queued.item
        if item == nil {
            guard await isSettled() else { return .stuck(at: .send, .unsettled) }
            guard await isWanted() else { return .stuck(at: .send, .cancelled) }
            guard now() < lastSend else { return .stuck(at: .send, .tooSlow) }
        }
        guard await writeDown() else { return .stuck(at: .send, .notSaved) }
        // One from an earlier test that could not take it back is enough.
        if item == nil {
            let sent = await agent.send(message, to: conversation) {
                // The user has the last word: they may cancel while the rest is being looked at.
                guard await mayGoOut(), await isWanted() else { return false }
                return now() < lastSend
            }
            switch sent {
            case .queued(let found): item = found
            case .notStarted: return .stuck(at: .send, await isWanted() ? now() < lastSend ? .notSent : .tooSlow : .cancelled)
            case .failed, .unclear:
                // It can be in the queue all the same, or even have been taken already.
                item = await agent.findQueued(in: conversation).item
                let isOver = if case .failed = sent { true } else { false }
                if item == nil, let trouble = await lost(in: conversation, after: earlier, isOver: isOver, agent) {
                    return .stuck(at: .send, trouble)
                }
            }
        }

        reports.add(.at(.start))
        var turn: Turn
        switch await start(of: item, in: conversation, after: earlier, before: began + limit - reserve, agent, isWanted) {
        case .turn(let started): turn = started
        case .trouble(let trouble): return .stuck(at: .start, trouble)
        }

        reports.add(.at(.answer))
        while true {
            switch turn.state {
            case .completed: return .passed(after: now().timeIntervalSince(began))
            case .failed: return .stuck(at: .answer, .failed)
            case .stopped: return .stuck(at: .answer, .stoppedByUser)
            case .running: break
            }
            guard await isWanted() else { return .stuck(at: .answer, .cancelled) }
            guard now() < began + limit else { return .stuck(at: .answer, .tooSlow) }
            try? await Task.sleep(for: interval)
            guard case .turn(let id, let state) = await agent.lastTurn(of: conversation) else { continue }
            // With another turn after it, ours is over.
            turn = Turn(id: turn.id, state: id == turn.id ? state : .completed)
        }
    }

    /// Passes the reports on, one at a time, and says something itself when the time is up.
    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private let report: @Sendable (Progress) -> Void
        private var last: Progress?

        init(_ report: @escaping @Sendable (Progress) -> Void) { self.report = report }

        func add(_ progress: Progress) {
            lock.withLock {
                last = progress
                report(progress)
            }
        }

        func timeIsUp() {
            lock.withLock {
                guard case .at(let step) = last else { return }
                // The message can be on its way, and what happens to it is not known yet.
                report(.stuck(at: step, step == .send || step == .start ? .notStarted(isTakenBack: false) : .tooSlow))
            }
        }
    }

    private struct Turn {
        var id: String
        var state: LastTurn.State
    }

    private enum Start {
        case turn(Turn)
        case trouble(Trouble)
    }

    /// Waits until the message has become a turn, and takes it back when that takes too long.
    private func start(
        of item: String?, in conversation: String, after earlier: String?, before deadline: Date,
        _ agent: any AgentConnector, _ isWanted: @Sendable () async -> Bool
    ) async -> Start {
        let queued = now()
        var wakes = 0
        while true {
            if await look(in: conversation, after: earlier, agent).turn != nil {
                // The user can start one as well, before ours is taken.
                switch await agent.findQueued(in: conversation) {
                case .missing:
                    // Ours is gone, so it is the newest turn, or one before that.
                    if let turn = await look(in: conversation, after: earlier, agent).turn { return .turn(turn) }
                case .found(let waiting):
                    switch await agent.withdraw(waiting, from: conversation) {
                    case .withdrawn: return .trouble(.busy)
                    case .failed: return .trouble(.notStarted(isTakenBack: false))
                    case .gone: break
                    }
                case .unreadable: break
                }
            }
            let isWanted = await isWanted()
            guard isWanted, now() < deadline else {
                switch await agent.withdraw(item, from: conversation) {
                case .withdrawn: return .trouble(isWanted ? .notStarted(isTakenBack: true) : .cancelled)
                case .failed: return .trouble(.notStarted(isTakenBack: false))
                case .gone:
                    // Taken in this very moment.
                    let turn = await look(in: conversation, after: earlier, agent).turn
                    return turn.map(Start.turn) ?? .trouble(.notStarted(isTakenBack: false))
                }
            }
            if wakes < 2, now().timeIntervalSince(queued) >= timing.beforeQuietWake + TimeInterval(wakes) * timing.afterWake {
                await agent.wake(conversation, quietly: wakes == 0)
                wakes += 1
            }
            try? await Task.sleep(for: interval)
        }
    }

    private enum Look {
        case turn(Turn)
        case nothingNew
        case unreadable

        var turn: Turn? { if case .turn(let turn) = self { turn } else { nil } }
    }

    private func look(in conversation: String, after earlier: String?, _ agent: any AgentConnector) async -> Look {
        switch await agent.lastTurn(of: conversation) {
        case .turn(let id, let state) where id != earlier: .turn(Turn(id: id, state: state))
        case .turn, .none: .nothingNew
        case .unreadable: .unreadable
        }
    }

    /// Sending failed and the message is not in the queue. Nil when it runs already.
    /// - Parameter isOver: The command has come to its end, so nothing can turn up later.
    private func lost(in conversation: String, after earlier: String?, isOver: Bool, _ agent: any AgentConnector) async -> Trouble? {
        switch await agent.withdraw(nil, from: conversation) {
        case .withdrawn: return .notStarted(isTakenBack: true)
        case .gone where isOver: break
        case .failed, .gone: return .notStarted(isTakenBack: false)
        }
        // It may have been taken a moment ago, so look twice before saying that nothing was sent.
        for attempt in 1...2 {
            switch await look(in: conversation, after: earlier, agent) {
            case .turn: return nil
            case .unreadable: return .notStarted(isTakenBack: false)
            case .nothingNew: if attempt == 1 { try? await Task.sleep(for: interval) }
            }
        }
        return .notSent
    }
}

/// For the log.
extension ConnectionTest.Progress: CustomStringConvertible {
    public var description: String {
        switch self {
        case .at(let step): "at \(step)"
        case .passed(let seconds): "passed after \(Int(seconds)) s"
        case .stuck(let step, let trouble): "stuck at \(step): \(trouble)"
        }
    }
}
