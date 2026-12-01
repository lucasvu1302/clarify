import AppKit
import Foundation
import Security

/// Cuts the code for other processors out of an app of the user: it makes a copy that keeps this Mac's code only,
/// checks the copy's signature, and only then puts the copy in the app's place, the app going to the Trash. Apps of
/// another user or of the system are never cut. The tests replace each step, so no test copies or changes an app
/// (ADR-CLARIFY-2026-10-30-004, spec 30-012, D4).
struct AppThinner: Sendable {
    /// Why a swap failed with the app no longer in its place.
    enum SwapError: Error, Equatable {
        /// The app went to the Trash, and neither its copy nor the app itself could take its place again.
        case leftInTrash
    }

    /// The processor whose code the copies keep.
    let processor: UniversalBinaries.Processor
    /// The real paths of the bundles of the apps that are open.
    let openApps: @Sendable () -> Set<String>
    /// Makes the copy in a folder of its own on the app's volume and returns it; nil when it could not, or when the copy
    /// still holds code for another processor (`thinnedCopy`).
    let makeCopy: @Sendable (_ app: URL, _ processor: UniversalBinaries.Processor) async -> URL?
    /// Whether a copy's signature holds, for each architecture, its nested code and in its strict form.
    let isValidlySigned: @Sendable (URL) -> Bool
    /// The user and group that own an app, or nil when they cannot be read.
    let owner: @Sendable (URL) -> AdministratorShell.Owner?
    /// Moves an app to the Trash and its copy into its place, as this user; puts the app back when the copy cannot
    /// take its place, and throws.
    let swap: @Sendable (_ app: URL, _ copy: URL) throws -> Void
    /// Removes a copy that will not be used, with the folder made for it.
    let discard: @Sendable (URL) -> Void

    /// This Mac's: ditto makes the copy, Security.framework checks it, and FileManager moves the files.
    static let live = AppThinner(
        processor: UniversalBinaries.thisMac,
        openApps: {
            Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path })
        },
        makeCopy: { app, processor in
            await AppThinner.thinnedCopy(of: app, keeping: processor) { app, copy, architectures in
                let status = await CommandRunner().run(
                    URL(fileURLWithPath: "/usr/bin/ditto"),
                    arguments: architectures.flatMap { ["--arch", $0] } + [app.path, copy.path])
                return status == 0
            }
        },
        isValidlySigned: { url in
            var code: SecStaticCode?
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
            let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
            return SecStaticCodeCheckValidityWithErrors(code, flags, nil, nil) == errSecSuccess
        },
        owner: { AppThinner.ownerOf($0) },
        swap: { app, copy in
            try AppThinner.swap(app, with: copy) { url in
                try TrashMover.trashRecordingLanding(url)
            }
        },
        discard: { AppThinner.removeCopy($0) }
    )

    /// A thinner for scanners whose tests clean no app: it keeps Apple silicon's code, sees no app open and makes no
    /// copy, and reads an app's owner as this Mac does, so a scan lists the apps the test made.
    static let unavailable = AppThinner(
        processor: UniversalBinaries.arm64, openApps: { [] }, makeCopy: { _, _ in nil },
        isValidlySigned: { _ in false },
        owner: { AppThinner.ownerOf($0) }, swap: { _, _ in throw CocoaError(.featureUnsupported) }, discard: { _ in })

    /// Makes `app`'s copy in a folder of its own on the app's volume through `copier`, which copies `app` to the path it
    /// is given keeping the code of the architectures it is given, and says whether it could. The copy is kept only when
    /// it holds no code for another processor than `processor` and nothing a copy made as the user cannot keep: a
    /// copier can leave another processor's code in place, as the ditto of GitHub's macOS 27.0.1 runner kept the x86_64
    /// slice in its copy of `/usr/bin/true`, and such a copy would free nothing. A measure a stop cut short proves
    /// nothing, so a stopped clean keeps no copy either. Nil when there is no copy to keep.
    static func thinnedCopy(
        of app: URL, keeping processor: UniversalBinaries.Processor,
        copier: (_ app: URL, _ copy: URL, _ architectures: [String]) async -> Bool
    ) async -> URL? {
        guard
            let folder = try? FileManager.default.url(
                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        else { return nil }
        let copy = folder.appendingPathComponent(app.lastPathComponent)
        let architectures = processor == UniversalBinaries.arm64 ? ["arm64", "arm64e"] : ["x86_64", "x86_64h"]
        guard await copier(app, copy, architectures),
            UniversalBinaries.measure(app: copy, keeping: processor)?.bytes == 0, !Task.isCancelled
        else {
            AppThinner.removeCopy(copy)
            return nil
        }
        return copy
    }

    /// The user and group that own `app`, as its attributes say.
    static func ownerOf(_ app: URL) -> AdministratorShell.Owner? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: app.path),
            let user = attributes[.ownerAccountID] as? NSNumber,
            let group = attributes[.groupOwnerAccountID] as? NSNumber
        else { return nil }
        return AdministratorShell.Owner(user: user.uint32Value, group: group.uint32Value)
    }

    /// Moves `app` to the Trash through `trash`, which returns where it went, then `copy` into its place, and removes the
    /// folder made for the copy. When the copy cannot take the place, the app goes back and the error is thrown; when
    /// the app cannot go back either, `SwapError.leftInTrash` is. When `trash` throws, nothing has changed.
    static func swap(_ app: URL, with copy: URL, trash: (URL) throws -> URL?) throws {
        let trashed = try trash(app)
        do {
            try FileManager.default.moveItem(at: copy, to: app)
        } catch {
            guard let trashed, (try? FileManager.default.moveItem(at: trashed, to: app)) != nil else {
                throw SwapError.leftInTrash
            }
            throw error
        }
        rmdir(copy.deletingLastPathComponent().path)
    }

    /// Removes `copy`, which Clarify made, then the folder made for it once that is empty.
    private static func removeCopy(_ copy: URL) {
        try? FileManager.default.removeItem(at: copy)
        rmdir(copy.deletingLastPathComponent().path)
    }
}
