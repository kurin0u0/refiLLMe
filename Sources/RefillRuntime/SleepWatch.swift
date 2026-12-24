/// Tells whether the Mac is awake. macOS announces most of it, but not everything.
public struct SleepWatch: Sendable {
    /// After announcing the sleep, macOS waits up to 30 seconds for everybody to finish. The screen may be on until then.
    private static let longestGoodbye = Duration.seconds(60)

    private var goesToSleepAt: ContinuousClock.Instant?

    public init() {}

    public mutating func willSleep(at now: ContinuousClock.Instant = .now) { goesToSleepAt = now }
    public mutating func didWake() { goesToSleepAt = nil }

    /// Now and then a sleeping Mac wakes up with a dark screen, for moments too short for any work, and tells nobody.
    /// It does not say either that it stays awake after all. So with the screen on much later, it is awake.
    public func isAwake(isScreenOn: Bool, at now: ContinuousClock.Instant = .now) -> Bool {
        guard let goesToSleepAt else { return true }
        return isScreenOn && now - goesToSleepAt > Self.longestGoodbye
    }
}
