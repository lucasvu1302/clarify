import AppKit
import ClarifyPresentation

// Draws Clarify's screens to PNG files (`make snapshots` / `make snapshots-vi`) or renders deterministic 30 FPS
// Retina showcase MP4s + PNG posters (`--showcase-videos <output-dir>`) offscreen.

let launchMode: ShowcaseLaunchMode
do {
    launchMode = try ShowcaseLaunchMode.parse(arguments: CommandLine.arguments)
} catch {
    FileHandle.standardError.write(
        Data("usage: ClarifySnapshots [--showcase-videos] <output folder> [-AppleLanguages \"(vi)\"]\n".utf8)
    )
    exit(2)
}

let outputDirPath: String =
    switch launchMode {
    case .snapshots(let dir), .showcaseVideos(let dir):
        dir
    }
let output = URL(fileURLWithPath: outputDirPath, isDirectory: true)
do {
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
} catch {
    FileHandle.standardError.write(Data("ClarifySnapshots: cannot create \(output.path): \(error)\n".utf8))
    exit(1)
}

// Isolate UserDefaults strictly to a snapshot bundle domain (`com.lucasvu-labs.clarify.snapshots.*`), never touching
// the user's Clarify.app preferences. Parallel `--showcase-videos` processes use process-local volatile registration
// defaults (paired with CLI `-clarify.settings.*` arguments) so concurrent `en` and `vi` runs never race on `cfprefsd`.
if let domain = Bundle.main.bundleIdentifier, domain.hasPrefix("com.lucasvu-labs.clarify.snapshots.") {
    switch launchMode {
    case .snapshots:
        UserDefaults.standard.removePersistentDomain(forName: domain)
    case .showcaseVideos:
        UserDefaults.standard.register(defaults: [
            "clarify.settings.playSounds": false,
            "clarify.settings.enableMenu": false,
            "clarify.settings.showSuggestions": true,
        ])
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
application.appearance = NSAppearance(named: .darkAqua)

switch launchMode {
case .snapshots:
    SnapshotRenderer.outputFolder = output
    SnapshotScenes.renderAll()
    if !SnapshotRenderer.failures.isEmpty {
        print("snapshots missing: \(SnapshotRenderer.failures.joined(separator: ", "))")
        exit(1)
    }
case .showcaseVideos:
    do {
        try ShowcaseVideoScenes.renderAll(to: output)
    } catch {
        FileHandle.standardError.write(Data("showcase videos failed: \(error)\n".utf8))
        exit(1)
    }
}
exit(0)
