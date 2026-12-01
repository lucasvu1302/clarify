import ClarifyDomain
import ClarifyHelperInterface
import Foundation
import os

@testable import ClarifyData

/// A helper that stages for real, as the user, into a temporary staging folder: items under `allowedPrefix`, or that
/// the policy allows, and plists under it as daemons. What it does after staging the test chooses, and it records
/// each request.
final class StagingHelperObject: NSObject, ClarifyHelperProtocol, @unchecked Sendable {
    /// What the helper does with a stage request.
    enum Behavior: Sendable {
        /// Stages the item and replies with where it is.
        case stage
        /// Stages the item and drops the connection without replying.
        case stageThenDrop
        /// Drops the connection without doing anything.
        case drop
        /// Replies that it refuses.
        case refuse
        /// Replies with a staged path outside the staging folder.
        case replyOutside
    }

    private let stagingRoot: URL
    private let allowedPrefix: String
    private let behavior: Behavior
    private let daemonReply: String?
    private let maintenance: [String?]
    private let log = OSAllocatedUnfairLock(initialState: [String]())

    init(
        stagingRoot: URL, allowedPrefix: String, behavior: Behavior = .stage, daemonReply: String? = nil,
        maintenance: [String?] = []
    ) {
        self.stagingRoot = stagingRoot
        self.allowedPrefix = allowedPrefix
        self.behavior = behavior
        self.daemonReply = daemonReply
        self.maintenance = maintenance
    }

    var requests: [String] { log.withLock { $0 } }

    func helperVersion(withReply reply: @escaping @Sendable (String) -> Void) {
        reply("test")
    }

    func stageItemForTrash(
        atPath path: String, allowSymlink: Bool, unloadingDaemon: Bool,
        withReply reply: @escaping @Sendable (String?, String?) -> Void
    ) {
        let name = URL(fileURLWithPath: path).lastPathComponent
        log.withLock { $0.append((unloadingDaemon ? "unload+stage " : "stage ") + name) }
        switch behavior {
        case .refuse:
            reply(nil, "Refused: the item is outside what ClarifyHelper may stage.")
            return
        case .drop:
            NSXPCConnection.current()?.invalidate()
            return
        case .replyOutside:
            reply("/private/var/tmp/elsewhere/" + name, nil)
            return
        case .stage, .stageThenDrop:
            break
        }
        guard let target = PrivilegedPathPolicy.resolvedTarget(ofPath: path), target.path.hasPrefix(allowedPrefix)
        else {
            reply(nil, "Refused: outside the test's folder.")
            return
        }
        do {
            let staged = try StageMover.stage(
                target, in: stagingRoot, owner: StageMover.Owner(user: getuid(), group: getgid()),
                hooks: .observing { _, _ in })
            if case .stageThenDrop = behavior {
                NSXPCConnection.current()?.invalidate()
                return
            }
            reply(staged.path(percentEncoded: false), nil)
        } catch {
            reply(nil, error.localizedDescription)
        }
    }

    func stageSymbolCache(withReply reply: @escaping @Sendable (String?, String?) -> Void) {
        log.withLock { $0.append("symbols") }
        reply(nil, "not in these tests")
    }

    func setDaemonEnabled(plistPath: String, enabled: Bool, withReply reply: @escaping @Sendable (String?) -> Void) {
        log.withLock {
            $0.append("\(enabled ? "enable" : "disable") \(URL(fileURLWithPath: plistPath).lastPathComponent)")
        }
        reply(daemonReply)
    }

    func runMaintenanceTask(_ taskKey: String, withReply reply: @escaping @Sendable (String?) -> Void) {
        let index = log.withLock { log -> Int in
            log.append("task \(taskKey)")
            return log.filter { $0.hasPrefix("task ") }.count - 1
        }
        if index < maintenance.count, let answer = maintenance[index], answer == "drop" {
            NSXPCConnection.current()?.invalidate()
            return
        }
        reply(index < maintenance.count ? maintenance[index] : nil)
    }
}

/// An anonymous listener exporting one helper object to every connection.
final class HelperTestListener: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let listener = NSXPCListener.anonymous()
    private let exported: NSObject

    init(_ exported: NSObject) {
        self.exported = exported
        super.init()
        listener.delegate = self
        listener.resume()
    }

    deinit {
        listener.invalidate()
    }

    @Sendable func connect() -> NSXPCConnection? {
        NSXPCConnection(listenerEndpoint: listener.endpoint)
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ClarifyHelperService.makeInterface()
        connection.exportedObject = exported
        connection.resume()
        return true
    }
}

/// A Trash for the tests: moves what it is given into a folder, refusing with a permission error what `refuses` names.
func testTrash(_ folder: URL, refuses: @escaping @Sendable (URL) -> Bool = { _ in false }) -> TrashMover {
    TrashMover { url in
        if refuses(url) {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        }
        try FileManager.default.moveItem(
            at: url, to: folder.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)"))
    }
}
