import ClarifyDomain
import Foundation
import Testing

@Suite("SafetyExclusionPolicy")
struct SafetyExclusionPolicyTests {
    private let home = FileManager.default.homeDirectoryForCurrentUser.standardized.path

    @Test(arguments: [
        "/System", "/System/Library/Fonts", "/bin/ls", "/usr/sbin/cron", "/Library/Apple/x", "/private/var/db/y",
    ])
    func protectsSystemPaths(_ path: String) {
        #expect(SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: path)))
    }

    @Test(arguments: ["/usr/local/bin/tool", "/Library/Applemania", "/Library/Caches/com.example", "/tmp/file"])
    func leavesOtherSystemPathsAlone(_ path: String) {
        #expect(!SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: path)))
    }

    @Test func protectsTheUsersDocumentsAndICloudDrive() {
        for folder in ["Documents", "Desktop/notes.txt", "Pictures", "Music", "Movies", "Library/Mobile Documents/x"] {
            #expect(SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: home + "/" + folder)))
        }
        #expect(!SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: home + "/Downloads/installer.dmg")))
        #expect(!SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: home + "/DocumentsBackup")))
    }

    @Test func protectsClarifyItself() {
        #expect(SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: "/Applications/Clarify.app/Contents")))
        #expect(
            SafetyExclusionPolicy.isProtected(
                url: URL(fileURLWithPath: home + "/Library/Caches/com.lucasvu-labs.clarify")))
    }

    /// isProtected compares paths as APFS does, whatever their case, and takes /var, /tmp and /etc for the /private
    /// folders they link to; the path is standardized, and any path holding "Clarify.app" counts as Clarify's.
    @Test(arguments: [
        ("/private/var/db/x", true), ("/var/db/x", true), ("/VAR/DB/x", true), ("/tmp/../System/x", true),
        ("/system/x", true), ("/SYSTEM/LIBRARY/x", true), ("/System/x", true), ("/etc/hosts", false),
        ("/private/etc/hosts", false), ("/var/folders/x", false), ("/private/var/folders/x", false),
        ("/Users/x/NotClarify.app/y", true), ("/Users/x/notclarify.APP/y", true),
        ("/Users/x/Library/Caches/COM.LUCASVU-LABS.CLARIFY", true), ("/usr/local/bin/tool", false),
    ])
    func isProtectedComparesAsAPFSDoes(_ path: String, _ expected: Bool) {
        #expect(SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: path)) == expected)
    }

    /// The roots, the home and its top-level folders, the system prefixes and Clarify itself are refused as they are,
    /// whatever their case, and /private/var, /private/etc, /tmp and /private/tmp with /var and /etc.
    @Test(arguments: [
        "/", "/Users", "/Applications", "/Library", "/System", "/Volumes", "/private", "/var", "/usr", "/bin", "/sbin",
        "/etc", "/dev", "/cores", "/usr/bin/ls", "/Applications/Clarify.app", "/private/var", "/private/etc", "/tmp",
        "/private/tmp", "/Private/Var", "/SYSTEM", "/applications", "/users", "/Applications/CLARIFY.app",
    ])
    func isSystemOrRootProtectedRefuses(_ path: String) {
        #expect(SafetyExclusionPolicy.isSystemOrRootProtected(url: URL(fileURLWithPath: path)))
    }

    @Test func isSystemOrRootProtectedRefusesTheHomeAndItsTopLevelFolders() {
        for path in [home, home + "/Documents", home + "/Downloads", home + "/Library", home + "/Desktop"] {
            #expect(SafetyExclusionPolicy.isSystemOrRootProtected(url: URL(fileURLWithPath: path)), "\(path)")
        }
        for path in [home + "/Documents/a.txt", home + "/Library/Caches", home + "/Downloads/a.dmg"] {
            #expect(!SafetyExclusionPolicy.isSystemOrRootProtected(url: URL(fileURLWithPath: path)), "\(path)")
        }
    }

    /// The home and its folders are found whatever the case they are written in.
    @Test func theHomeIsFoundWhateverItsCase() {
        let lower = home.lowercased()
        let upper = home.uppercased()
        #expect(SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: lower + "/documents/a.txt")))
        #expect(SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: upper + "/LIBRARY/MOBILE DOCUMENTS/x")))
        #expect(SafetyExclusionPolicy.isSystemOrRootProtected(url: URL(fileURLWithPath: lower)))
        #expect(SafetyExclusionPolicy.isSystemOrRootProtected(url: URL(fileURLWithPath: upper + "/DESKTOP")))
        #expect(!SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: lower + "/downloads/a.dmg")))
    }

    /// What the user may pick: inside the roots, but not the roots themselves.
    @Test(arguments: [
        "/var/folders/x", "/private/var/folders/x", "/etc/hosts", "/private/etc/hosts", "/tmp/x", "/usr/local",
        "/Applications/Other.app",
    ])
    func isSystemOrRootProtectedLetsThrough(_ path: String) {
        #expect(!SafetyExclusionPolicy.isSystemOrRootProtected(url: URL(fileURLWithPath: path)))
    }

    @Test func allowsThirdPartyInstallerReceiptsWhileKeepingSystemDatabasesAndAppleReceiptsProtected() {
        #expect(
            !SafetyExclusionPolicy.isProtected(
                url: URL(fileURLWithPath: "/private/var/db/receipts/com.acme.prostudio.pkg.bom")))
        #expect(
            !SafetyExclusionPolicy.isProtected(
                url: URL(fileURLWithPath: "/var/db/receipts/com.acme.prostudio.pkg.plist")))
        #expect(SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: "/private/var/db/receipts")))
        #expect(
            SafetyExclusionPolicy.isProtected(
                url: URL(fileURLWithPath: "/private/var/db/receipts/com.apple.pkg.Core.bom")))
        #expect(
            SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: "/private/var/db/receipts/nested/evil.plist")))
        #expect(SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: "/private/var/db/TCC.db")))
    }

    @Test func protectsRestrictedSystemAppsSecurityToolsAndIgnoredAppsWhileAllowingRemovableAppleApps() {
        let ignored = IgnoreList([IgnoreCategory.uninstaller.rawValue: ["/Applications/Pinned.app"]])
        #expect(
            SafetyExclusionPolicy.isAppProtected(
                bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"),
                bundleIdentifier: "com.apple.Safari",
                isSystemRestricted: true))
        #expect(
            SafetyExclusionPolicy.isAppProtected(
                bundleURL: URL(fileURLWithPath: "/System/Applications/Calculator.app"),
                bundleIdentifier: "com.apple.calculator",
                isSystemRestricted: false))
        #expect(
            SafetyExclusionPolicy.isAppProtected(
                bundleURL: URL(fileURLWithPath: "/Applications/Little Snitch.app"),
                bundleIdentifier: "at.obdev.littlesnitch",
                isSystemRestricted: false))
        #expect(
            SafetyExclusionPolicy.isAppProtected(
                bundleURL: URL(fileURLWithPath: "/Applications/Pinned.app"),
                bundleIdentifier: "com.vendor.pinned",
                isSystemRestricted: false,
                ignoreList: ignored))
        #expect(
            !SafetyExclusionPolicy.isAppProtected(
                bundleURL: URL(fileURLWithPath: "/Applications/GarageBand.app"),
                bundleIdentifier: "com.apple.garageband10",
                isSystemRestricted: false,
                ignoreList: ignored))
    }

    /// Only the Uninstaller's list keeps an app from being uninstalled or reset: an app kept out of update checks, or
    /// a folder kept out of Duplicates, is still removable, and the refusal never says "protected location" for it
    /// (UL18).
    @Test func onlyTheUninstallersListProtectsAnApp() {
        let ignored = IgnoreList([
            IgnoreCategory.updater.rawValue: ["/Applications/Xcode.app"],
            IgnoreCategory.duplicates.rawValue: ["/Applications"],
            IgnoreCategory.uninstaller.rawValue: ["/Applications/Pinned.app"],
        ])
        #expect(
            !SafetyExclusionPolicy.isAppProtected(
                bundleURL: URL(fileURLWithPath: "/Applications/Xcode.app"), bundleIdentifier: "com.apple.dt.Xcode",
                ignoreList: ignored))
        #expect(
            !SafetyExclusionPolicy.isAppProtected(
                bundleURL: URL(fileURLWithPath: "/Applications/Slack.app"),
                bundleIdentifier: "com.tinyspeck.slackmacgap", ignoreList: ignored))
        #expect(
            SafetyExclusionPolicy.isAppProtected(
                bundleURL: URL(fileURLWithPath: "/Applications/Pinned.app"), bundleIdentifier: "com.vendor.pinned",
                ignoreList: ignored))
    }
}
