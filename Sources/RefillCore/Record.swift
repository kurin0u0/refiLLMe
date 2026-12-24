import Foundation

/// Where one stop has got to. The path is drawn in docs/codex-auto-continue/lld-opus.md.
public enum Phase: String, Codable, Sendable {
    case waiting
    case askingQuota
    case checking
    /// On disk before the command runs, so a crash cannot lead to a second message.
    case sending
    /// The command did not end well. Waiting a moment before looking in the queue.
    case verifying
    case looking
    case queued
    case withdrawing
    case remindOnly
    case attention
    case done

    /// Between the first question and a certain answer. One at a time per agent.
    var isBusy: Bool {
        switch self {
        case .askingQuota, .checking, .sending, .verifying, .looking: true
        default: false
        }
    }
}

public enum Outcome: String, Codable, Sendable {
    case continued
    case continuedByUser
    case skipped
    /// The chance came too long after the reset.
    case tooLate
    /// Only reminded, and nobody asked for more.
    case reminded
}

public struct Record: Codable, Equatable, Identifiable, Sendable {
    /// What the user wants done with a message that is already on its way.
    public enum Cancellation: String, Codable, Sendable {
        case skipped
        /// Paused or quit: take it back and wait.
        case hold
    }

    public var stop: QuotaStop
    public var phase: Phase
    /// When this phase began.
    public var since: Date
    /// When to act next, if nothing happens before.
    public var due: Date?
    public var reason: Reason?
    public var outcome: Outcome?
    /// The user asked for this one, so the rules that only remind do not apply.
    public var isApproved = false
    /// Sends that certainly did not go out.
    public var attempts = 0
    /// False when the last send may have gone out.
    public var mayRetry = true
    /// From then on, a message that is not in the queue was not sent.
    public var certainAt: Date?
    public var queueItem: String?
    public var wakes = 0
    /// Questions in a row that could not be answered although the Mac was online.
    public var failedAsks = 0
    public var cancellation: Cancellation?
    /// The user has been told that the message may still run, and has put it aside. It still counts until then.
    public var isDismissed = false
    /// The newest turn since the stop, seen while a message of ours may still be out.
    public var newTurn: NewTurn?

    public var id: StopID { stop.id }

    public init(stop: QuotaStop, phase: Phase, since: Date, due: Date? = nil, reason: Reason? = nil) {
        self.stop = stop
        self.phase = phase
        self.since = since
        self.due = due
        self.reason = reason
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        stop = try values.decode(QuotaStop.self, forKey: .stop)
        phase = try values.decode(Phase.self, forKey: .phase)
        since = try values.decode(Date.self, forKey: .since)
        try values.read(&due, .due)
        try values.read(&reason, .reason)
        try values.read(&outcome, .outcome)
        try values.read(&isApproved, .isApproved)
        try values.read(&attempts, .attempts)
        try values.read(&mayRetry, .mayRetry)
        try values.read(&certainAt, .certainAt)
        try values.read(&queueItem, .queueItem)
        try values.read(&wakes, .wakes)
        try values.read(&failedAsks, .failedAsks)
        try values.read(&cancellation, .cancellation)
        try values.read(&isDismissed, .isDismissed)
        try values.read(&newTurn, .newTurn)
    }

    public var isActive: Bool { phase != .done }

    /// Something for the user to see or to wait for.
    public var isPending: Bool { isActive && !isDismissed }

    /// On its way to being continued, without anything left to do for the user.
    public var isUnderWay: Bool { isActive && phase != .attention && phase != .remindOnly }

    /// A message that is on its way has to come back.
    var isUnwanted: Bool { cancellation != nil || newTurn != nil }

    /// Ours, unless our message is still in the queue.
    var turnMaybeOurs: NewTurn? { newTurn?.starter == .user ? nil : newTurn }

    /// A message of ours may be in the agent's queue, or on its way there.
    /// Not to be told from `queueItem`, which is only known when all went well.
    public var mayHaveMessageOut: Bool {
        switch phase {
        case .sending, .verifying, .looking, .queued, .withdrawing:
            return true
        case .attention:
            return reason == .unclear || reason == .queuedNotStarted || reason == .mayStillRun
        case .waiting, .askingQuota, .checking, .remindOnly, .done:
            return false
        }
    }
}

/// A message of the connection test.
public struct TestMessage: Codable, Equatable, Sendable {
    public var agent: Agent
    public var sentAt: Date

    public init(agent: Agent, sentAt: Date) {
        self.agent = agent
        self.sentAt = sentAt
    }
}

/// Everything that has to survive a restart. Saved in `state.json`.
public struct State: Codable, Equatable, Sendable {
    public var version = 1
    public var isPaused = false
    /// Active records and the finished ones of the last weeks, oldest stop first.
    public var records: [Record] = []
    /// By conversation.
    public var chains: [String: Chain] = [:]
    /// What the connection test has sent and may still be in the queue. By conversation.
    public var tests: [String: TestMessage] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try values.read(&version, .version)
        try values.read(&isPaused, .isPaused)
        try values.read(&records, .records)
        try values.read(&chains, .chains)
        try values.read(&tests, .tests)
    }

    /// Nothing is waiting or on its way in this conversation, so the connection test may use it.
    public func isFree(_ conversation: String, of agent: Agent) -> Bool {
        !records.contains { $0.isActive && $0.id.agent == agent && $0.stop.conversation == conversation }
    }

    /// The last finished ones for the list, newest first.
    public func recent(_ count: Int = 20) -> [Record] {
        Array(records.filter { !$0.isPending }.sorted { $0.since > $1.since }.prefix(count))
    }
}
