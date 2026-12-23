import Foundation

/// What the user has chosen. Saved in `settings.json`.
public struct Settings: Codable, Equatable, Sendable {
    public enum FullAccessChoice: String, Codable, Sendable {
        /// Not asked yet. Treated like `remindOnly`.
        case undecided
        case remindOnly
        case continueToo
    }

    public var version = 1
    public var fullAccess = FullAccessChoice.undecided
    public var continuesAfterWeekly = false
    /// Stop after this many automatic turns without a word from the user.
    public var maxInARow = 10
    /// Too late to continue this long after the reset.
    public var maxHoursLate = 24
    public var notifiesWaiting = true
    public var notifiesContinued = true
    public var notifiesAttention = true
    /// Agents the user leaves to another tool.
    public var unmanaged: Set<Agent> = []
    /// Conversations that stopped before this are only shown.
    public var firstLaunch: Date?
    public var finishedSetup = false

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Settings()
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            try values.decodeIfPresent(T.self, forKey: key) ?? fallback
        }
        version = try read(.version, defaults.version)
        fullAccess = try read(.fullAccess, defaults.fullAccess)
        continuesAfterWeekly = try read(.continuesAfterWeekly, defaults.continuesAfterWeekly)
        maxInARow = try read(.maxInARow, defaults.maxInARow)
        maxHoursLate = try read(.maxHoursLate, defaults.maxHoursLate)
        notifiesWaiting = try read(.notifiesWaiting, defaults.notifiesWaiting)
        notifiesContinued = try read(.notifiesContinued, defaults.notifiesContinued)
        notifiesAttention = try read(.notifiesAttention, defaults.notifiesAttention)
        unmanaged = try read(.unmanaged, defaults.unmanaged)
        firstLaunch = try values.decodeIfPresent(Date.self, forKey: .firstLaunch)
        finishedSetup = try read(.finishedSetup, defaults.finishedSetup)
    }
}

/// Waiting times. Kept in one place so tests can name them.
public enum Timing {
    /// Extra wait after the reported reset, to stay clear of the edge.
    public static let afterReset: TimeInterval = 60
    /// Ask again this long after a question went unanswered.
    public static let askAgain: TimeInterval = 60
    /// Give up on the quota after this long online without an answer.
    public static let giveUpAsking: TimeInterval = 20 * 60
    /// Let a failed command settle before looking for its message.
    public static let beforeLooking: TimeInterval = 30
    /// Codex looks at its queue every 10 seconds.
    public static let beforeQuietWake: TimeInterval = 20
    public static let afterWake: TimeInterval = 40
    public static let retry: TimeInterval = 5 * 60
    public static let maxAttempts = 5
    /// Stopped again within this long after continuing counts as turned away at the door.
    public static let turnedAway: TimeInterval = 5 * 60
    public static let maxTurnedAway = 3
    /// An answer that takes longer than this is not coming.
    public static let answerLimit: TimeInterval = 180
    /// Keep the Mac awake for a continued turn, but not for ever.
    public static let maxRunning: TimeInterval = 6 * 3600
    /// How long a finished stop is remembered.
    public static let remember: TimeInterval = 30 * 86400
}
