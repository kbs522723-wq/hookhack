import Testing
@testable import HookHackCore

@Test func schemaVersionIsPositive() {
    #expect(CoreInfo.schemaVersion > 0)
}
