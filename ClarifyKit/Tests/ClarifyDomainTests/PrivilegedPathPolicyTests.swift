import ClarifyDomain
import Foundation
import Testing

@Suite("PrivilegedPathPolicy")
struct PrivilegedPathPolicyTests {
    @Test("allows third-party system Library entries, receipts, CLI links and non-restricted apps")
    func allowsValidPrivilegedTargets() throws {
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Application Support/Zoom"))
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Caches/com.spotify.client"))
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/LaunchDaemons/com.docker.vmnetd.plist"))
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/PrivilegedHelperTools/com.docker.vmnetd"))
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Users/Shared/Library/Application Support/Figma"))
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/private/var/db/receipts/com.docker.pkg.bom"))
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/private/var/db/receipts/com.docker.pkg.plist"))
        #expect(
            PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/usr/local/bin/code",
                allowSymlink: true,
                isSymbolicLink: true))
        #expect(
            PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/Applications/Docker.app",
                isRestrictedApp: false))
    }

    @Test("rejects Apple, Clarify, security tools, TCC databases, non-link /usr/local/bin binaries and restricted apps")
    func rejectsProtectedAndUnsafePaths() {
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Application Support"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Application Support/Apple/AssetCache"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Application Support/com.apple.TCC/TCC.db"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Apple/System"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/SystemExtensions/ext"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/LaunchDaemons/COM.CROWDSTRIKE.falcon.plist"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/Library/LaunchDaemons/com.lucasvu-labs.clarify.helper.plist"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/private/var/db/TCC.db"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/private/var/db/receipts/com.apple.pkg.CLTools.bom"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/private/var/db/receipts/com.lucasvu-labs.clarify.bom"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/usr/local/bin/brew",
                allowSymlink: true,
                isSymbolicLink: false))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/usr/local/bin/code",
                allowSymlink: false,
                isSymbolicLink: true))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/Applications/Docker.app",
                isRestrictedApp: true))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Applications/Clarify.app"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Applications/Falcon.app/Contents/Info.plist"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/etc/hosts"))

        // OS configuration subtrees and category folders inside /Library (F3)
        #expect(
            !PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/Library/Preferences/SystemConfiguration/preferences.plist"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Preferences/OpenDirectory/Configurations"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/Library/Preferences/DirectoryService/ContactsNodeConfig.plist"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/Library/Preferences/Audio/com.apple.audio.SystemSettings.plist"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Preferences/Logging/Subsystems"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Preferences/Security"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Preferences/.GlobalPreferences.plist"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Logs/DiagnosticReports"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Audio/Plug-Ins/HAL"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Audio/Plug-Ins/Components"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Audio/Plug-Ins/VST3"))
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Logs/DiagnosticReports/Zoom-2026.ips"))
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver"))
        // Avid's shared folders hold every vendor's AAX plug-ins: only the plug-ins go (lane B, UL27)
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Application Support/Avid"))
        #expect(
            !PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Application Support/Avid/Audio/Plug-Ins"))
        #expect(
            PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: "/Library/Application Support/Avid/Audio/Plug-Ins/Vendor.aaxplugin"))
    }

    @Test("validates launchd daemon bootout paths and toggle labels")
    func validatesLaunchdBootoutAndToggling() {
        #expect(PrivilegedPathPolicy.allowsBootout(ofResolvedPath: "/Library/LaunchDaemons/com.docker.vmnetd.plist"))
        #expect(!PrivilegedPathPolicy.allowsBootout(ofResolvedPath: "/Library/LaunchAgents/com.docker.agent.plist"))
        #expect(
            !PrivilegedPathPolicy.allowsBootout(ofResolvedPath: "/Library/LaunchDaemons/sub/com.docker.vmnetd.plist"))
        #expect(!PrivilegedPathPolicy.allowsBootout(ofResolvedPath: "/Library/LaunchDaemons/com.apple.xpc.plist"))
        #expect(
            !PrivilegedPathPolicy.allowsBootout(
                ofResolvedPath: "/Library/LaunchDaemons/com.lucasvu-labs.clarify.helper.plist"))

        #expect(PrivilegedPathPolicy.allowsToggling(label: "com.docker.vmnetd"))
        #expect(!PrivilegedPathPolicy.allowsToggling(label: "com.apple.tccd"))
        #expect(!PrivilegedPathPolicy.allowsToggling(label: "com.lucasvu-labs.clarify.helper"))
        #expect(!PrivilegedPathPolicy.allowsToggling(label: "com.crowdstrike.falcon"))
        #expect(!PrivilegedPathPolicy.allowsToggling(label: "../bad"))
        #expect(!PrivilegedPathPolicy.allowsToggling(label: "ab"))
    }

    @Test("splits a path through the resolver it is given and touches no disk itself")
    func splitsThroughTheGivenResolver() {
        let resolved = PrivilegedPathPolicy.target(
            ofPath: "/var/folders/LinkToReal",
            resolvingFolder: { folder in
                folder == "/var/folders" ? "/private/var/folders" : nil
            })
        #expect(resolved == PrivilegedPathPolicy.Target(folder: "/private/var/folders", name: "LinkToReal"))
        #expect(PrivilegedPathPolicy.target(ofPath: "/missing/item", resolvingFolder: { _ in nil }) == nil)
        #expect(PrivilegedPathPolicy.target(ofPath: "relative/path", resolvingFolder: { $0 }) == nil)
        #expect(
            PrivilegedPathPolicy.target(ofPath: "/Library/Caches/../Keychains/System.keychain", resolvingFolder: { $0 })
                == nil)
        #expect(PrivilegedPathPolicy.target(ofPath: "/Library/Caches/a\u{0}b", resolvingFolder: { $0 }) == nil)
    }

    @Test("folds names as the file system does, so a long s or a ligature cannot pass for another name")
    func foldsNamesAsTheFileSystemDoes() {
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Logs/Diagnoſticreports"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Application Support/CraſhReporter"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Preferences/.GlobalPreferenceſ.plist"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Preferences/SyﬆemConfiguration"))
        #expect(PrivilegedPathPolicy.isProtectedName("com.jamfſoftware.task.1"))
        #expect(!PrivilegedPathPolicy.allowsToggling(label: "com.jamfſoftware.task.1"))
        #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Caches/vendor\u{0}x"))
    }

    @Test("keeps the jobs of security, device management and VPN tools out of the helper's reach")
    func protectsSecurityAndManagementJobs() {
        for label in [
            "com.microsoft.fresno", "com.microsoft.dlp.daemon", "com.jamf.protect.daemon", "io.kandji.KandjiAgent",
            "com.paloaltonetworks.gp.pangpsd", "com.zscaler.service", "com.cisco.anyconnect.vpnagentd",
            "com.cisco.secureclient.vpnagentd", "com.opendns.osx.RoamingClientConfigUpdater",
            "com.malwarebytes.mbam.rtprotection.daemon", "com.objective-see.lulu", "com.google.santa.daemon",
            "com.northpolesec.santa.daemon",
        ] {
            #expect(!PrivilegedPathPolicy.allowsToggling(label: label), "\(label)")
            #expect(!PrivilegedPathPolicy.allowsBootout(ofResolvedPath: "/Library/LaunchDaemons/\(label).plist"))
            #expect(!PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/LaunchAgents/\(label).plist"))
        }
        #expect(PrivilegedPathPolicy.allowsToggling(label: "com.cisco.webex.helper"))
        #expect(PrivilegedPathPolicy.allowsStaging(ofResolvedPath: "/Library/Application Support/com.jamf.cache"))
    }

    @Test("lets the user's own agents be switched by any well-formed label and keeps the strict rule for daemons")
    func switchesUserAgentsByAnyWellFormedLabel() {
        #expect(
            PrivilegedPathPolicy.allowsTogglingStartupItem(label: "homebrew.mxcl.postgresql@16", domain: .userAgent))
        #expect(PrivilegedPathPolicy.allowsTogglingStartupItem(label: "com.apple.questd", domain: .userAgent))
        #expect(PrivilegedPathPolicy.allowsTogglingStartupItem(label: "AppleUpdater", domain: .userAgent))
        #expect(!PrivilegedPathPolicy.allowsTogglingStartupItem(label: "", domain: .userAgent))
        #expect(!PrivilegedPathPolicy.allowsTogglingStartupItem(label: "a/b", domain: .userAgent))
        #expect(!PrivilegedPathPolicy.allowsTogglingStartupItem(label: "a\nb", domain: .userAgent))
        #expect(
            PrivilegedPathPolicy.allowsTogglingStartupItem(label: "homebrew.mxcl.redis@7", domain: .systemAgent))
        #expect(!PrivilegedPathPolicy.allowsTogglingStartupItem(label: "com.apple.questd", domain: .systemAgent))
        #expect(!PrivilegedPathPolicy.allowsTogglingStartupItem(label: "com.jamf.agent", domain: .systemAgent))
        #expect(!PrivilegedPathPolicy.allowsTogglingStartupItem(label: "org.vendor@2", domain: .systemDaemon))
        #expect(PrivilegedPathPolicy.allowsTogglingStartupItem(label: "com.docker.vmnetd", domain: .systemDaemon))
        #expect(!PrivilegedPathPolicy.allowsTogglingStartupItem(label: "com.docker.vmnetd", domain: .loginItem))
    }

    /// The Domain layer reads no disk and imports Foundation alone (AGENTS.md, ADR-CLARIFY-2026-10-29-002).
    @Test func theDomainImportsFoundationAlone() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyDomain")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        try #require(files.count > 10)
        var others: [String] = []
        for file in files {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            where line.hasPrefix("import ") && line != "import Foundation" {
                others.append("\(file.lastPathComponent): \(line)")
            }
        }
        #expect(others == [])
    }
}
