import Foundation

/// The product a conversation lives in.
public enum Agent: String, Codable, CaseIterable, Sendable {
    case codex
    case antigravity
}

/// Names one quota stop. Subtasks carry the turn of the main conversation that started them,
/// so a conversation and its subtasks stopping together share one `StopID`.
public struct StopID: Hashable, Codable, Sendable {
    public let agent: Agent
    public let turn: String

    public init(agent: Agent, turn: String) {
        self.agent = agent
        self.turn = turn
    }
}

public enum QuotaWindow: String, Codable, Sendable {
    case fiveHour
    case weekly
}

/// How much a conversation may do without asking.
public enum Access: String, Codable, Sendable {
    /// Something still asks the user first, or the sandbox holds it back.
    case limited
    /// "Full access, never ask".
    case full
    /// Could not be read. Never continued without the user.
    case unreadable
}

/// A conversation that ran into the quota.
public struct QuotaStop: Codable, Equatable, Identifiable, Sendable {
    public var id: StopID
    /// The main conversation. Messages only ever go here, never to a subtask.
    public var conversation: String
    public var title: String
    public var stoppedAt: Date
    public var window: QuotaWindow
    public var resetsAt: Date
    /// The reset time was worked out, not reported.
    public var resetIsEstimate: Bool
    public var access: Access
    /// False when the program that created the conversation is not one we know.
    public var originIsKnown: Bool

    public init(
        id: StopID,
        conversation: String,
        title: String,
        stoppedAt: Date,
        window: QuotaWindow,
        resetsAt: Date,
        resetIsEstimate: Bool = false,
        access: Access,
        originIsKnown: Bool = true
    ) {
        self.id = id
        self.conversation = conversation
        self.title = title
        self.stoppedAt = stoppedAt
        self.window = window
        self.resetsAt = resetsAt
        self.resetIsEstimate = resetIsEstimate
        self.access = access
        self.originIsKnown = originIsKnown
    }
}

/// A turn that began after a stop.
public struct NewTurn: Codable, Equatable, Sendable {
    public enum Starter: String, Codable, Sendable {
        /// A queued message, which is how refiLLMe sends.
        case queue
        case user
        case unknown
    }

    public var id: String
    public var startedAt: Date
    public var starter: Starter

    public init(id: String, startedAt: Date, starter: Starter) {
        self.id = id
        self.startedAt = startedAt
        self.starter = starter
    }
}

/// One the user can pick.
public struct Conversation: Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var lastUsed: Date

    public init(id: String, title: String, lastUsed: Date) {
        self.id = id
        self.title = title
        self.lastUsed = lastUsed
    }
}

// MARK: - Answers from an agent

public enum QuotaAnswer: Equatable, Sendable {
    case available
    case exhausted(QuotaWindow, resetsAt: Date)
    case unreadable(String)
}

public enum MovedOnAnswer: Equatable, Sendable {
    case no
    case yes(NewTurn)
    case unreadable(String)
}

public enum SendResult: Equatable, Sendable {
    /// The message is in the queue. `item` names it there, when known.
    case queued(item: String?)
    /// The command never ran, so nothing was sent.
    case notStarted(String)
    /// The command ran and reported an error. The message can still be in the queue.
    case failed(String)
    /// The command was cut short. Nobody knows.
    case unclear(String)
}

public enum QueueAnswer: Equatable, Sendable {
    case found(item: String)
    case missing
    case unreadable(String)

    public var item: String? {
        if case .found(let item) = self { item } else { nil }
    }
}

public enum WithdrawResult: Equatable, Sendable {
    case withdrawn
    /// No longer in the queue: the agent has already taken it.
    case gone
    case failed(String)
}

/// The newest turn of a conversation.
public enum LastTurn: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case running
        case completed
        case failed
        /// By the user.
        case stopped
    }

    case turn(id: String, State)
    case none
    case unreadable(String)
}
