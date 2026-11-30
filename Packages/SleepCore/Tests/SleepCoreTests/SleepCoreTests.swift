import Testing
@testable import SleepCore

@Test func versionIsSet() {
    #expect(!SleepCore.version.isEmpty)
}
