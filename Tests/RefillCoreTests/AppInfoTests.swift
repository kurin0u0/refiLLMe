import Testing
@testable import RefillCore

@Test func bundleIDHasNoPersonalDomain() {
    #expect(AppInfo.bundleID.hasPrefix("io.github."))
}
