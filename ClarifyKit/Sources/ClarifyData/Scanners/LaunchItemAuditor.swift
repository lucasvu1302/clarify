import ClarifyDomain
import Foundation

/// What starts with this Mac, audited layer by layer for `PersistenceScanner`: the running apps, the paths known malware
/// drops, the launch agents and daemons, the crontabs, Chrome's extensions and the Downloads folder.
struct LaunchItemAuditor: Sendable {
    let roots: PersistenceScanner.Roots

    /// Audits each layer in turn, reporting the progress from 0.04 to 1. `runningExecPaths` are the running apps, and
    /// `signatures` checks each binary the layers name once.
    func audit(
        runningExecPaths: [(name: String, path: String, bundleID: String?)], signatures: CodeSignatureVerifier,
        onProgress: @Sendable @escaping (Double) -> Void
    ) -> [PersistenceItem] {
        var results: [PersistenceItem] = []
        let fm = FileManager.default
        let home = roots.home

        // Layer 0: the running apps

        let totalProcs = max(1, runningExecPaths.count)
        for (idx, proc) in runningExecPaths.enumerated() {
            if Task.isCancelled { break }
            let p = proc.path
            // Skip Apple system-sealed /System/Library binaries for speed, audit third-party & user processes
            if !p.hasPrefix("/System/") && !p.hasPrefix("/usr/libexec/") {
                // Only a suspicious app is kept, so only its reason is set (spec 30-008, R6).
                var reason: String?
                if PersistenceScanner.isTemporaryOrHiddenPath(p) {
                    reason = String(localized: "Active process running from temporary or hidden path (\(p))")
                } else if signatures.signature(of: p).isTampered {
                    reason = String(localized: "Running process has tampered digital signature (\(p))")
                }
                if let reason {
                    results.append(
                        PersistenceItem(
                            name: proc.name,
                            location: .loginItem,
                            executablePath: p,
                            isSuspicious: true,
                            reason: reason
                        ))
                }
            }
            if idx % 6 == 0 {
                onProgress(0.04 + 0.24 * (Double(idx + 1) / Double(totalProcs)))
            }
        }

        // A cancelled audit stops between its layers; the screen that cancelled it drops what it returns.
        guard !Task.isCancelled else { return results }

        // Layer 1: Known macOS Malware Drop Paths
        for rule in roots.malwareDropPaths where fm.fileExists(atPath: rule.path) {
            results.append(
                PersistenceItem(
                    name: rule.threatName,
                    location: .systemLaunchDaemon,
                    executablePath: rule.path,
                    isSuspicious: true,
                    reason: String(localized: "Known macOS malware drop path (\(rule.threatName))")
                ))
        }

        guard !Task.isCancelled else { return results }

        // Layer 2: LaunchAgents, LaunchDaemons & PrivilegedHelperTools + Real SecStaticCode Signature Verification
        let scanTargets: [(URL, PersistenceItem.Location)] = [
            (home.appendingPathComponent("Library/LaunchAgents"), .userLaunchAgent),
            (roots.library.appendingPathComponent("LaunchAgents"), .systemLaunchAgent),
            (roots.library.appendingPathComponent("LaunchDaemons"), .systemLaunchDaemon),
        ]

        var currentProgress: Double = 0.28
        let step = 0.44 / Double(scanTargets.count)

        for (dirURL, location) in scanTargets {
            guard
                let files = try? fm.contentsOfDirectory(
                    at: dirURL,
                    includingPropertiesForKeys: [.isSymbolicLinkKey]
                )
            else {
                currentProgress += step
                onProgress(min(0.75, currentProgress))
                continue
            }

            let plistFiles = files.filter { $0.pathExtension == "plist" }
            for (idx, file) in plistFiles.enumerated() {
                if Task.isCancelled { break }
                if (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    continue
                }
                let name = file.deletingPathExtension().lastPathComponent
                var isSuspicious = false
                // Only what the checks below find: a launch item is called signed only when its program's signature
                // passed the check (ADR-CLARIFY-2026-10-29-004, spec 30-008, R1).
                var reasonText = String(localized: "Launch item")
                var targetExecutablePath = file.path

                if let dict = NSDictionary(contentsOf: file) as? [String: Any] {
                    let programArgs = dict["ProgramArguments"] as? [String] ?? []
                    let program = (dict["Program"] as? String) ?? programArgs.first

                    // Check DYLD_INSERT_LIBRARIES dylib injection
                    if let envVars = dict["EnvironmentVariables"] as? [String: Any],
                        let dyld = envVars["DYLD_INSERT_LIBRARIES"] as? String,
                        !dyld.isEmpty
                    {
                        isSuspicious = true
                        reasonText = String(localized: "Suspicious DYLD_INSERT_LIBRARIES dylib injection (\(dyld))")
                    }

                    // Check inline shell dropper commands in ProgramArguments
                    let joinedArgs = programArgs.joined(separator: " ").lowercased()
                    if joinedArgs.contains("curl ") && joinedArgs.contains("| sh")
                        || joinedArgs.contains("base64 -d")
                        || joinedArgs.contains("security find-generic-password")
                    {
                        isSuspicious = true
                        reasonText = String(localized: "Suspicious inline shell payload in persistence arguments")
                    }

                    if let prog = program {
                        targetExecutablePath = prog
                        if PersistenceScanner.isTemporaryOrHiddenPath(prog) {
                            isSuspicious = true
                            reasonText = String(localized: "Executes from temporary or hidden directory (\(prog))")
                        } else if fm.fileExists(atPath: prog) {
                            // Verify real Apple Code Signature via Security.framework
                            let sig = signatures.signature(of: prog)
                            if sig.isTampered {
                                isSuspicious = true
                                reasonText = String(localized: "Broken or tampered digital signature (\(prog))")
                            } else if sig.isValid, !isSuspicious {
                                // A valid signature leaves an injected library or a shell payload suspicious, with
                                // that reason (spec 020, R5).
                                if let team = sig.teamID {
                                    reasonText = String(localized: "Verified Apple Developer signature (Team: \(team))")
                                } else {
                                    reasonText = String(localized: "Signed launch item")
                                }
                            }
                        }
                    }
                }

                results.append(
                    PersistenceItem(
                        name: name,
                        location: location,
                        executablePath: targetExecutablePath,
                        isSuspicious: isSuspicious,
                        reason: reasonText,
                        removalPath: file.path
                    ))

                let subProg = currentProgress + step * (Double(idx + 1) / Double(max(1, plistFiles.count)))
                onProgress(min(0.75, subProg))
            }
            currentProgress += step
            onProgress(min(0.75, currentProgress))
        }

        guard !Task.isCancelled else { return results }

        // Layer 3: Cronjobs & Periodic Persistence Audit
        let cronThreats = scanCronjobs()
        results.append(contentsOf: cronThreats)
        onProgress(0.82)

        guard !Task.isCancelled else { return results }

        // Layer 4: Chrome Browser Extensions Manifest & Payload Audit
        let chromeExtThreats = scanChromeExtensions(home: home)
        results.append(contentsOf: chromeExtThreats)
        onProgress(0.90)

        guard !Task.isCancelled else { return results }

        // Layer 5: Downloads, its scripts read for the stealer heuristics
        let downloadThreats = scanDownloadsForMalwarePayloads(home: home)
        results.append(contentsOf: downloadThreats)
        onProgress(1.0)

        return results
    }

    private func scanCronjobs() -> [PersistenceItem] {
        var threats: [PersistenceItem] = []
        let cronPaths = roots.cronPaths
        let fm = FileManager.default

        for path in cronPaths where fm.fileExists(atPath: path) {
            if let content = try? String(contentsOfFile: path, encoding: .utf8) {
                let lower = content.lowercased()
                if (lower.contains("curl ") && lower.contains("| sh"))
                    || lower.contains("base64 -d")
                    || lower.contains("/tmp/.")
                {
                    threats.append(
                        PersistenceItem(
                            name: String(localized: "Cronjob: \(URL(fileURLWithPath: path).lastPathComponent)"),
                            location: .systemLaunchDaemon,
                            executablePath: path,
                            isSuspicious: true,
                            reason: String(localized: "Suspicious scheduled command in system crontab")
                        ))
                }
            }
        }
        return threats
    }

    private func scanChromeExtensions(home: URL) -> [PersistenceItem] {
        var threats: [PersistenceItem] = []
        let extRoot = home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Extensions")
        let fm = FileManager.default
        guard
            let extIDs = try? fm.contentsOfDirectory(
                at: extRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        else { return [] }

        for extDir in extIDs {
            let versions =
                (try? fm.contentsOfDirectory(
                    at: extDir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
            for verDir in versions {
                let manifestURL = verDir.appendingPathComponent("manifest.json")
                guard let data = try? Data(contentsOf: manifestURL),
                    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                else { continue }

                let name = (json["name"] as? String) ?? extDir.lastPathComponent
                let permissions = (json["permissions"] as? [String]) ?? []
                let updateURL = (json["update_url"] as? String) ?? ""

                // Flag sideloaded extension with high-risk cookie & webRequest interception and no Web Store update URL
                if updateURL.isEmpty
                    && permissions.contains("cookies")
                    && permissions.contains("webRequestBlocking")
                    && (permissions.contains("<all_urls>") || permissions.contains("*://*/*"))
                {
                    threats.append(
                        PersistenceItem(
                            name: String(localized: "Chrome Extension: \(name)"),
                            location: .userLaunchAgent,
                            executablePath: manifestURL.path,
                            isSuspicious: true,
                            reason: String(
                                localized:
                                    "Unlisted browser extension intercepting cookies and all URLs (\(extDir.lastPathComponent))"
                            ),
                            removalPath: extDir.path
                        ))
                }
            }
        }
        return threats
    }

    /// The extensions of the Downloads files read for the stealer heuristics.
    static let inspectableExtensions: Set<String> = ["sh", "command", "py", "scpt", "osascript", "bin", "run"]

    /// Whether a Downloads file of extension `ext` and `size` bytes is read for the stealer heuristics: one of
    /// `inspectableExtensions`, or a file with no extension, under the 512 KiB they check (spec 020, R4).
    static func inspectsPayload(extension ext: String, size: Int64) -> Bool {
        (inspectableExtensions.contains(ext) || ext.isEmpty) && size < 524_288
    }

    private func scanDownloadsForMalwarePayloads(home: URL) -> [PersistenceItem] {
        var threats: [PersistenceItem] = []
        let downloadsDir = home.appendingPathComponent("Downloads")
        let fm = FileManager.default
        guard
            let files = try? fm.contentsOfDirectory(
                at: downloadsDir,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        else { return [] }

        for file in files {
            let ext = file.pathExtension.lowercased()
            let sz = PersistenceScanner.fileSize(at: file)
            guard sz > 0 else { continue }

            // The stealer heuristics on the files `inspectsPayload` reads (< 512 KB)
            if Self.inspectsPayload(extension: ext, size: sz),
                let data = try? Data(contentsOf: file, options: [.mappedIfSafe]),
                let content = String(data: data, encoding: .utf8)?.lowercased()
            {
                let stealsKeychain = PersistenceScanner.looksLikeKeychainStealer(content)
                let amosFakePrompt =
                    content.contains("osascript")
                    && content.contains("with hidden answer")
                    && content.contains("login.keychain-db")
                if stealsKeychain || amosFakePrompt {
                    threats.append(
                        PersistenceItem(
                            name: file.lastPathComponent,
                            location: .loginItem,
                            executablePath: file.path,
                            isSuspicious: true,
                            reason: String(localized: "Script that looks like a Keychain password stealer")
                        ))
                }
            }
        }
        return threats
    }
}
