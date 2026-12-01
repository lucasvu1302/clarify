import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Completion Screen

public struct JunkSweepCompleteView: View {
    public let title: String
    public let cleanedMetric: String
    public let subtitle: String
    public let details: [(label: String, value: String)]
    /// The outcome of each item the action left outside the Trash, shown as its note, with Show in Finder when the
    /// user can open where it waits.
    public let waiting: [RemovalOutcome.Status]
    public let accentColor: Color
    public let onDone: () -> Void

    @State private var showCheckmark = false

    public init(
        title: String = "Cleanup complete!",
        cleanedMetric: String,
        subtitle: String = "successfully cleaned",
        details: [(label: String, value: String)] = [],
        waiting: [RemovalOutcome.Status] = [],
        accentColor: Color = Palette.green1,
        onDone: @escaping () -> Void
    ) {
        self.title = title
        self.cleanedMetric = cleanedMetric
        self.subtitle = subtitle
        self.details = details
        self.waiting = waiting
        self.accentColor = accentColor
        self.onDone = onDone
    }

    /// The lines as shown: each label is Clarify's words, which `translate` puts in the interface's language; each value
    /// is a number or a name, shown as it is, as names never go through `translated` (AGENTS.md).
    static func shownLines(
        _ details: [(label: String, value: String)], translate: (String) -> String
    ) -> [(label: String, value: String)] {
        details.map { (translate($0.label), $0.value) }
    }

    public var body: some View {
        VStack(spacing: 26) {
            Spacer()

            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Palette.green1.opacity(0.45), accentColor.opacity(0.18), Color.clear],
                            center: .center,
                            startRadius: 12,
                            endRadius: 120
                        )
                    )
                    .frame(width: 240, height: 240)
                    .blur(radius: 16)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Palette.hex(0x28CD41), Palette.hex(0x03C503)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 116, height: 116)
                    .overlay(
                        Circle()
                            .strokeBorder(Palette.white60, lineWidth: 2)
                    )
                    .shadow(color: Palette.green1.opacity(0.5), radius: 22, x: 0, y: 10)
                    .scaleEffect(showCheckmark ? 1.0 : 0.5)

                Image(systemName: "checkmark")
                    .font(.system(size: 52, weight: .bold))
                    .foregroundColor(.white)
                    .scaleEffect(showCheckmark ? 1.0 : 0.3)
            }
            .onAppear {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.65)) {
                    showCheckmark = true
                }
            }

            VStack(spacing: 8) {
                Text(title.translated)
                    .font(.system(size: 30, weight: .light))
                    .foregroundColor(Palette.white92Header)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // A number the screen already put in words, with a unit or a count.
                    Text(verbatim: cleanedMetric)
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Palette.green1, .white],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                    Text(subtitle.translated)
                        .font(.system(size: 18, weight: .regular))
                        .foregroundColor(Palette.white75)
                }
            }

            if !details.isEmpty {
                HStack(spacing: 16) {
                    ForEach(Array(Self.shownLines(details) { $0.translated }.enumerated()), id: \.offset) { _, item in
                        VStack(spacing: 4) {
                            Text(verbatim: item.value)
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                            Text(verbatim: item.label)
                                .font(.system(size: 12))
                                .foregroundColor(Palette.white60)
                        }
                        .frame(minWidth: 130)
                        .clarifyCardStyle(cornerRadius: 14, padding: 14)
                    }
                }
            }

            if !waiting.isEmpty {
                // The list keeps its own height while it fits, and scrolls once it would push Done out of the window;
                // it takes the room left before the spacers do (T11 review F6).
                ViewThatFits(in: .vertical) {
                    waitingList
                    ScrollView { waitingList }
                }
                .frame(maxWidth: 620, maxHeight: 150)
                .layoutPriority(1)
            }

            Spacer()

            PillButton(title: "Done", icon: "checkmark.circle.fill", isPrimary: true, tint: accentColor, action: onDone)
                .padding(.bottom, 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Each item left outside the Trash: its note, which names where it waits, and Show in Finder when the user can
    /// open that folder.
    private var waitingList: some View {
        VStack(spacing: 8) {
            ForEach(Array(waiting.enumerated()), id: \.offset) { _, status in
                HStack(spacing: 12) {
                    Text(verbatim: RemovalNotes.note(for: status) ?? "")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.white75)
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                    if let place = RemovalNotes.location(for: status) {
                        StagedPlaceButton(place: place, accent: accentColor)
                    }
                }
            }
        }
    }
}
