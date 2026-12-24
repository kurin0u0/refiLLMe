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
        case notSent
        /// Queued, but nothing came of it. It has been taken back, or not.
        case notStarted(isTakenBack: Bool)
        case failed
        case stoppedByUser
        case tooSlow
        case cancelled
    }

    public enum Progress: Equatable, Sendable {
        case at(Step)
        case passed(after: TimeInterval)
        case stuck(at: Step, Trouble)
    }

    /// For everything together.
    public var limit: TimeInterval = 180
    /// Kept free at the end, to take the message back.
    public var reserve: TimeInterval = 15
    public var interval: Duration = .seconds(2)
    /// The same waits as for a real message.
    public var timing = Timing()
    public var now: @Sendable () -> Date = { Date() }

    public init() {}

    /// - Parameter isWanted: Asked again and again. Once it is not, the message is taken back if it has not begun to run.
    public func run(
        _ message: String, in conversation: String, through agent: any AgentConnector,
        isWanted: @Sendable () async -> Bool = { true }, report: @Sendable (Progress) -> Void
    ) async {
        let began = now()
        report(.at(.quota))
        switch await agent.quota() {
        case .available: break
        case .exhausted(_, let resetsAt): return report(.stuck(at: .quota, .exhausted(until: resetsAt)))
        case .unreadable: return report(.stuck(at: .quota, .quotaUnreadable))
        }

        report(.at(.send))
        let earlier: String?
        switch await agent.lastTurn(of: conversation) {
        case .turn(_, .running): return report(.stuck(at: .send, .busy))
        case .turn(let id, _): earlier = id
        case .none: earlier = nil
        case .unreadable: return report(.stuck(at: .send, .conversationUnreadable))
        }
        var item: String?
        switch await agent.findQueued(in: conversation) {
        case .found(let waiting):
            // From an earlier test that could not take it back. One is enough.
            item = waiting
        case .unreadable:
            return report(.stuck(at: .send, .conversationUnreadable))
        case .missing:
            switch await agent.send(message, to: conversation, ifWanted: isWanted) {
            case .queued(let found): item = found
            case .notStarted: return report(.stuck(at: .send, await isWanted() ? .notSent : .cancelled))
            case .failed, .unclear:
                // It can be in the queue all the same, or even have been taken already.
                item = await agent.findQueued(in: conversation).item
                if item == nil, let trouble = await lost(in: conversation, after: earlier, agent) {
                    return report(.stuck(at: .send, trouble))
                }
            }
        }

        report(.at(.start))
        let queued = now()
        var wakes = 0
        var turn: (id: String, state: LastTurn.State)?
        while turn == nil {
            turn = await look(in: conversation, after: earlier, agent).turn
            if turn != nil { break }
            let isWanted = await isWanted()
            guard isWanted, now() < began + limit - reserve else {
                switch await agent.withdraw(item, from: conversation) {
                case .withdrawn: return report(.stuck(at: .start, isWanted ? .notStarted(isTakenBack: true) : .cancelled))
                case .failed: return report(.stuck(at: .start, .notStarted(isTakenBack: false)))
                case .gone:
                    // Taken in this very moment.
                    turn = await look(in: conversation, after: earlier, agent).turn
                    if turn == nil { return report(.stuck(at: .start, .notStarted(isTakenBack: false))) }
                }
                break
            }
            if wakes < 2, now().timeIntervalSince(queued) >= timing.beforeQuietWake + TimeInterval(wakes) * timing.afterWake {
                await agent.wake(conversation, quietly: wakes == 0)
                wakes += 1
            }
            try? await Task.sleep(for: interval)
        }

        report(.at(.answer))
        while let current = turn {
            switch current.state {
            case .completed: return report(.passed(after: now().timeIntervalSince(began)))
            case .failed: return report(.stuck(at: .answer, .failed))
            case .stopped: return report(.stuck(at: .answer, .stoppedByUser))
            case .running: break
            }
            guard await isWanted() else { return report(.stuck(at: .answer, .cancelled)) }
            guard now() < began + limit else { return report(.stuck(at: .answer, .tooSlow)) }
            try? await Task.sleep(for: interval)
            guard case .turn(let id, let state) = await agent.lastTurn(of: conversation) else { continue }
            // With another turn after it, ours is over.
            turn = (current.id, id == current.id ? state : .completed)
        }
    }

    private enum Look {
        case turn(id: String, state: LastTurn.State)
        case nothingNew
        case unreadable

        var turn: (id: String, state: LastTurn.State)? {
            if case .turn(let id, let state) = self { (id, state) } else { nil }
        }
    }

    private func look(in conversation: String, after earlier: String?, _ agent: any AgentConnector) async -> Look {
        switch await agent.lastTurn(of: conversation) {
        case .turn(let id, let state) where id != earlier: .turn(id: id, state: state)
        case .turn, .none: .nothingNew
        case .unreadable: .unreadable
        }
    }

    /// Sending failed and the message is not in the queue. Nil when it runs already.
    private func lost(in conversation: String, after earlier: String?, _ agent: any AgentConnector) async -> Trouble? {
        switch await agent.withdraw(nil, from: conversation) {
        case .withdrawn: return .notStarted(isTakenBack: true)
        case .failed: return .notStarted(isTakenBack: false)
        case .gone: break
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
