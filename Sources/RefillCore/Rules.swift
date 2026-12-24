import Foundation

/// Why a conversation is not simply continued.
public enum Reason: String, Codable, Sendable {
    // Shown, but only continued when the user says so.
    case stoppedBeforeSetup
    case unknownOrigin
    case weekly
    case accessUnreadable
    case fullAccess
    case tooManyInARow

    // Needs the user.
    case turnedAway
    case quotaUnreadable
    case conversationUnreadable
    case sendFailed
    /// The message may or may not have gone out. It is not sent again.
    case unclear
    case queuedNotStarted
    /// The user stopped it, but the message could not be taken back.
    case mayStillRun

    // Finished differently than asked.
    case tooLateToStop
}

public enum Verdict: Equatable, Sendable {
    /// The user leaves this agent to another tool.
    case ignore
    case proceed
    case remind(Reason)
    case attention(Reason)
}

/// How often refiLLMe has continued one conversation in a row, up to our last message there.
/// Only says something about a stop at the end of the turn that message started.
public struct Chain: Codable, Equatable, Sendable {
    /// The turn our last message started.
    public var startedTurn: String
    public var continuedAt: Date
    public var inARow: Int
    /// How many of those before this turn stopped again right away, in a row.
    public var turnedAway: Int
    /// That turn is still at work, as far as we know.
    public var isRunning: Bool

    public init(startedTurn: String, continuedAt: Date, inARow: Int = 1, turnedAway: Int = 0, isRunning: Bool = false) {
        self.startedTurn = startedTurn
        self.continuedAt = continuedAt
        self.inARow = inARow
        self.turnedAway = turnedAway
        self.isRunning = isRunning
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(startedTurn: try values.decode(String.self, forKey: .startedTurn), continuedAt: try values.decode(Date.self, forKey: .continuedAt))
        try values.read(&inARow, .inARow)
        try values.read(&turnedAway, .turnedAway)
        try values.read(&isRunning, .isRunning)
    }

    /// Our message has continued this stop with a new turn. Any other turn in between starts the count again.
    init(_ turn: NewTurn, continuing stop: QuotaStop, after earlier: Chain?, timing: Timing) {
        let earlier = earlier?.startedTurn == stop.id.turn ? earlier : nil
        self.init(
            startedTurn: turn.id, continuedAt: turn.startedAt,
            inARow: (earlier?.inARow ?? 0) + 1, turnedAway: earlier?.turnedAway(with: stop, timing) ?? 0
        )
    }

    func turnedAway(with stop: QuotaStop, _ timing: Timing) -> Int {
        stop.stoppedAt.timeIntervalSince(continuedAt) < timing.turnedAway ? turnedAway + 1 : 0
    }
}

public enum Rules {
    /// Decides once when a conversation stops and again right before sending. First match wins.
    public static func verdict(
        for stop: QuotaStop, chain: Chain?, settings: Settings, timing: Timing = Timing()
    ) -> Verdict {
        if settings.unmanaged.contains(stop.id.agent) { return .ignore }
        guard let setUpAt = settings.setUpAt, stop.stoppedAt >= setUpAt else {
            return .remind(.stoppedBeforeSetup)
        }
        if !stop.originIsKnown { return .remind(.unknownOrigin) }
        if stop.window == .weekly, !settings.continuesAfterWeekly { return .remind(.weekly) }
        switch stop.access {
        case .unreadable:
            return .remind(.accessUnreadable)
        case .full where settings.fullAccess != .continueToo:
            return .remind(.fullAccess)
        case .full, .limited:
            break
        }
        if let chain, chain.startedTurn == stop.id.turn {
            if chain.inARow >= settings.maxInARow { return .remind(.tooManyInARow) }
            if chain.turnedAway(with: stop, timing) >= Count.maxTurnedAway { return .attention(.turnedAway) }
        }
        return .proceed
    }
}
