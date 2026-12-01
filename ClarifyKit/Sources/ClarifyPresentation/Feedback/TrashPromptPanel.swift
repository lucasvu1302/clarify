import AppKit
import ClarifyDomain
import SwiftUI

/// Non-activating floating HUD panel presented when an uninstalled `.app` arrives in the Trash with leftovers in the
/// home folder. Never steals keyboard focus or uses macOS Notification Center (`INV2`).
@MainActor
final class TrashPromptPanel: TrashPromptPresenting {
    enum Choice: Equatable {
        /// Move these ticked leftovers to the Trash.
        case moveToTrash(Set<URL>)
        case keepFiles
        case ignoreApp(bundleID: String)
        /// Close the result.
        case done
    }

    static let width: CGFloat = 388

    private let screenFrame: () -> NSRect
    /// The panel on screen, if any.
    private(set) var window: NSPanel?

    /// A panel shown at the top right of the frame `screenFrame` gives: the main screen's visible frame in the app.
    init(
        screenFrame: @escaping () -> NSRect = {
            NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        }
    ) {
        self.screenFrame = screenFrame
    }

    func show(_ model: TrashPromptModel) {
        dismiss()
        let height = TrashPromptHUDView.height(forRows: model.leftovers.count)
        let visibleFrame = screenFrame()
        let origin = NSPoint(
            x: visibleFrame.maxX - Self.width - 18,
            y: visibleFrame.maxY - height - 18
        )

        let panel = NSPanel(
            contentRect: NSRect(origin: origin, size: NSSize(width: Self.width, height: height)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: TrashPromptHUDView(model: model))
        panel.orderFrontRegardless()
        window = panel
    }

    /// Hides the panel at once and lets go of its view and the panel on the next turn of the main actor, so the
    /// button inside it that closed it finishes handling its click first, as
    /// `StatusBarMenuController.releaseContentWhenHidden` does.
    func dismiss() {
        guard let panel = window else { return }
        window = nil
        panel.orderOut(nil)
        Task { @MainActor in
            panel.contentView = nil
            panel.close()
        }
    }
}

/// The prompt's content: the trashed app, its leftovers each with a tick and its size, and Keep, Move to Trash and
/// Don't Ask Again; while the move runs, a spinner; then what moved and each leftover that stayed with why.
struct TrashPromptHUDView: View {
    @ObservedObject var model: TrashPromptModel

    static let rowHeight: CGFloat = 34
    static let visibleRows = 5

    /// The panel's height for a list of `rows` leftovers: up to `visibleRows` show at once, the rest scroll.
    static func height(forRows rows: Int) -> CGFloat {
        16 + 42 + 12 + CGFloat(min(max(rows, 1), visibleRows)) * rowHeight + 12 + 28 + 16
    }

    private static let moveFill = Color(red: 0.85, green: 0.11, blue: 0.61)

    private var listHeight: CGFloat {
        CGFloat(min(max(model.leftovers.count, 1), Self.visibleRows)) * Self.rowHeight
    }

    private var headline: String {
        switch model.phase {
        case .review, .moving:
            if model.candidates.count == 1, let only = model.candidates.first {
                return String(localized: "\(only.displayName) Left Files Behind")
            }
            return String(localized: "\(model.candidates.count) Trashed Apps Left Files Behind")
        case .result(let result):
            if result.allMoved {
                return String(localized: "Leftovers Moved to the Trash")
            }
            return result.movedCount > 0
                ? String(localized: "Some Leftovers Stayed") : String(localized: "Nothing Was Moved")
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .review:
            return String(localized: "Tick the leftovers to move to the Trash.")
        case .moving:
            return String(localized: "Moving to the Trash…")
        case .result(let result):
            let size = ThemeStyle.formatBytes(result.movedBytes)
            switch result.movedCount {
            case 0: return RemovalNotes.notRemovedLine(count: result.stayed.count) ?? ""
            case 1: return String(localized: "One item moved to the Trash (\(size)).")
            default: return String(localized: "\(result.movedCount) items moved to the Trash (\(size)).")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            content
                .frame(height: listHeight, alignment: .top)
            footer
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.12, green: 0.10, blue: 0.18).opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                )
        )
    }

    private var header: some View {
        HStack(spacing: 12) {
            if let first = model.candidates.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: first.bundleURL.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 40, height: 40)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: headline)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text(verbatim: subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color.white.opacity(0.76))
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
        }
        .frame(height: 42)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .review, .moving:
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.leftovers) { leftover in
                        leftoverRow(leftover)
                    }
                }
            }
            .disabled(model.phase != .review)
        case .result(let result):
            if result.stayed.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(Palette.hex(0x22C78E))
                    Text(verbatim: subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.88))
                    Spacer(minLength: 0)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(result.stayed, id: \.url) { stayed in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: stayed.url.lastPathComponent)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(verbatim: stayed.note)
                                    .font(.system(size: 11))
                                    .foregroundColor(Color.white.opacity(0.70))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func leftoverRow(_ leftover: TrashedLeftover) -> some View {
        HStack(spacing: 10) {
            SquareCheckbox(
                isChecked: Binding(
                    get: { model.isSelected(leftover.url) },
                    set: { _ in model.toggle(leftover.url) }
                ),
                accent: Self.moveFill
            )

            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: leftover.url.lastPathComponent)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: (leftover.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 10.5))
                    .foregroundColor(Color.white.opacity(0.58))
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer(minLength: 6)

            Text(verbatim: ThemeStyle.formatBytes(leftover.sizeBytes))
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundColor(Color.white.opacity(0.82))
        }
        .frame(height: Self.rowHeight)
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 8) {
            switch model.phase {
            case .review:
                if model.offersDontAskAgain {
                    Button(action: model.dontAskAgain) {
                        Text("Don't Ask Again".translated)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Color.white.opacity(0.62))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button(action: model.keep) {
                    Text("Keep".translated)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.88))
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white.opacity(0.12))
                        )
                }
                .buttonStyle(.plain)

                Button(action: model.moveSelected) {
                    Text("Move to Trash".translated)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(model.canMove ? .white : Color.white.opacity(0.45))
                        .padding(.horizontal, 13)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(model.canMove ? Self.moveFill : Color.white.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!model.canMove)
            case .moving:
                Spacer()
                ProgressView()
                    .controlSize(.small)
                    .frame(height: 28)
            case .result:
                Spacer()
                Button(action: model.done) {
                    Text("Done".translated)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white.opacity(0.16))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 28)
    }
}
