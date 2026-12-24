import Testing
@testable import RefillRuntime

@Suite struct SleepWatchTests {
    private let start = ContinuousClock.now

    @Test("9.4: asleep from the announcement on, although the screen is still on then")
    func goodbye() {
        var watch = SleepWatch()
        #expect(watch.isAwake(isScreenOn: true, at: start))
        // The screen may be off for other reasons.
        #expect(watch.isAwake(isScreenOn: false, at: start))
        watch.willSleep(at: start)
        #expect(!watch.isAwake(isScreenOn: true, at: start))
        #expect(!watch.isAwake(isScreenOn: true, at: start + .seconds(30)))
        // Awake for a moment in the middle of the night, with a dark screen.
        #expect(!watch.isAwake(isScreenOn: false, at: start + .seconds(3600)))
        watch.didWake()
        #expect(watch.isAwake(isScreenOn: false, at: start + .seconds(7200)))
    }

    @Test("9.4: awake when the screen is on long after the announcement, also when nobody says so")
    func staysAwake() {
        var watch = SleepWatch()
        watch.willSleep(at: start)
        #expect(watch.isAwake(isScreenOn: true, at: start + .seconds(61)))
        // The next announcement counts from anew.
        watch.willSleep(at: start + .seconds(100))
        #expect(!watch.isAwake(isScreenOn: true, at: start + .seconds(110)))
    }
}
