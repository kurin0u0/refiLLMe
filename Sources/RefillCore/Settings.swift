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
    /// Other tools that are still there, but no longer continue anything by themselves. So says the user, by name.
    public var harmlessTools: Set<String> = []
    /// The tea house on top of the panel.
    public var showsCharacters = true
    /// When the user finished the first setup. Conversations that stopped before are only shown.
    public var setUpAt: Date?

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try values.read(&version, .version)
        try values.read(&fullAccess, .fullAccess)
        try values.read(&continuesAfterWeekly, .continuesAfterWeekly)
        try values.read(&maxInARow, .maxInARow)
        try values.read(&maxHoursLate, .maxHoursLate)
        try values.read(&notifiesWaiting, .notifiesWaiting)
        try values.read(&notifiesContinued, .notifiesContinued)
        try values.read(&notifiesAttention, .notifiesAttention)
        try values.read(&unmanaged, .unmanaged)
        try values.read(&harmlessTools, .harmlessTools)
        try values.read(&showsCharacters, .showsCharacters)
        try values.read(&setUpAt, .setUpAt)
    }
}

extension KeyedDecodingContainer {
    /// Keeps the default when the key is missing, because the file is from a version that did not have it yet.
    func read<Value: Decodable>(_ value: inout Value, _ key: Key) throws {
        value = try decodeIfPresent(Value.self, forKey: key) ?? value
    }

    func read<Value: Decodable>(_ value: inout Value?, _ key: Key) throws {
        value = try decodeIfPresent(Value.self, forKey: key) ?? value
    }
}

/// Waiting times. Tests with a real Codex use shorter ones.
public struct Timing: Equatable, Sendable {
    /// Extra wait after the reported reset, to stay clear of the edge.
    public var afterReset: TimeInterval = 60
    /// Ask again this long after a question went unanswered.
    public var askAgain: TimeInterval = 60
    /// Let a failed command settle before looking for its message.
    public var beforeLooking: TimeInterval = 30
    /// Codex looks at its queue every 10 seconds.
    public var beforeQuietWake: TimeInterval = 20
    public var afterWake: TimeInterval = 40
    public var retry: TimeInterval = 5 * 60
    /// Stopped again within this long after continuing counts as turned away at the door.
    public var turnedAway: TimeInterval = 5 * 60
    /// An answer that takes longer than this is not coming.
    public var answerLimit: TimeInterval = 180
    /// The Mac is kept awake for a continued turn, but not for ever.
    public var maxRunning: TimeInterval = 6 * 3600
    /// How long a finished stop is remembered.
    public var remember: TimeInterval = 30 * 86400

    public init() {}
}

/// How often something may happen.
public enum Count {
    /// Once a minute, so for twenty minutes. Counted and not timed, because nobody asks during a pause or while the Mac sleeps.
    public static let maxFailedAsks = 21
    public static let maxAttempts = 5
    public static let maxTurnedAway = 3
    /// Attempts to read the queue, once a minute, while it is not known whether our message is there.
    static let maxLooks = 3
}
