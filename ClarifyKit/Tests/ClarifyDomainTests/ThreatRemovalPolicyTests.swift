import ClarifyDomain
import Foundation
import Testing

/// What Security's Remove may move, for a Mac whose apps live in `/Applications` and `/Users/me/Applications` and
/// whose crontabs are `/etc/crontab` and `/usr/lib/cron/tabs`.
@Suite("ThreatRemovalPolicy")
struct ThreatRemovalPolicyTests {
    private static let policy = ThreatRemovalPolicy(
        applicationFolders: [
            URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/Users/me/Applications"),
        ],
        handEditedPaths: [URL(fileURLWithPath: "/etc/crontab"), URL(fileURLWithPath: "/usr/lib/cron/tabs")])

    @Test(
        arguments: [
            (nil, "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.noFile)"),
            ("Detected macOS threat", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.noFile)"),
            ("", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.noFile)"),
            ("/Applications", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.application)"),
            ("/Applications/X.app/Contents/MacOS/X", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.application)"),
            ("/applications/X.app/Contents/MacOS/X", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.application)"),
            (
                "/Users/me/Applications/Y.app/Contents/MacOS/Y",
                "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.application)"
            ),
            ("/Applications/../Applications/Z.app", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.application)"),
            ("/etc/crontab", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.editByHand)"),
            ("/usr/lib/cron/tabs/me", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.editByHand)"),
            ("/System/Library/x", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.protectedLocation)"),
            ("/usr/bin/curl", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.protectedLocation)"),
            ("/", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.protectedLocation)"),
            ("/Users", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.protectedLocation)"),
            ("/Library", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.protectedLocation)"),
            ("/private", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.protectedLocation)"),
            ("/Users/me", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.protectedLocation)"),
            ("/usr/lib/cron", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.protectedLocation)"),
            ("/Applicationsx/y", "move(/Applicationsx/y)"),
            ("/etc/crontabx", "move(/etc/crontabx)"),
            ("/Users/me/.hidden/agent", "move(/Users/me/.hidden/agent)"),
            ("/tmp/../tmp/.amos", "move(/tmp/.amos)"),
            ("/Library/LaunchAgents/com.pcv.hlpramc.plist", "move(/Library/LaunchAgents/com.pcv.hlpramc.plist)"),
        ] as [(String?, String)])
    func theVerdictForAPath(_ path: String?, _ expected: String) {
        #expect(Self.policy.verdict(for: path).described == expected)
    }

    /// A path whose real path, links resolved, falls under a rule is refused like that real path; the file moved is
    /// still the one at the path as written.
    @Test(
        arguments: [
            (
                "/Users/me/link/X.app/Contents/MacOS/X", "/Applications/X.app/Contents/MacOS/X",
                "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.application)"
            ),
            ("/Users/me/cron", "/etc/crontab", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.editByHand)"),
            ("/var/db/x", "/private/var/db/x", "refuse(ClarifyDomain.ThreatRemovalOutcome.Refusal.protectedLocation)"),
            ("/tmp/.amos", "/private/tmp/.amos", "move(/tmp/.amos)"),
        ] as [(String, String, String)])
    func theRealPathCountsToo(_ path: String, _ realPath: String, _ expected: String) {
        #expect(Self.policy.verdict(for: path, realPath: realPath).described == expected)
    }
}

extension ThreatRemovalPolicy.Verdict {
    /// The verdict as `move(<path>)` or `refuse(<refusal>)`.
    fileprivate var described: String {
        switch self {
        case .move(let url): "move(\(url.path))"
        case .refuse(let refusal): "refuse(\(String(reflecting: refusal)))"
        }
    }
}
