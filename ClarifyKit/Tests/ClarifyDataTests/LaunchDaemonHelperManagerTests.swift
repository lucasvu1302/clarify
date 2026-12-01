import ClarifyDomain
import Foundation
import ServiceManagement
import Testing

@testable import ClarifyData

/// The helper's status as Settings reads it: not found for a build or user the helper does not serve, even once it is
/// registered and allowed (spec 30-006, D8).
@Suite("LaunchDaemonHelperManager")
struct LaunchDaemonHelperManagerTests {
    @Test func aBuildOrUserTheHelperDoesNotServeFindsNoHelper() {
        let enabled = LaunchDaemonHelperManager(
            currentTeam: { "ABCDE12345" }, canUseHelper: { false }, readStatus: { .enabled }, performRegister: {})
        let usable = LaunchDaemonHelperManager(
            currentTeam: { "ABCDE12345" }, canUseHelper: { true }, readStatus: { .enabled }, performRegister: {})
        let unsigned = LaunchDaemonHelperManager(
            currentTeam: { nil }, canUseHelper: { true }, readStatus: { .enabled }, performRegister: {})

        #expect(enabled.status() == .notFound)
        #expect(usable.status() == .enabled)
        #expect(unsigned.status() == .notFound)
        #expect(throws: PrivilegedHelperError.unavailable) { try enabled.register() }
    }
}
