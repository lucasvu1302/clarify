import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Cached Genuine macOS System Folder Icon Renderer (Zero Main-Thread Disk I/O During Hover!)

struct StorageMapNativeFolderIcon: View {
    let node: StorageMapNode
    let size: CGFloat

    /// The icons Storage Map has drawn, by path, for as long as Clarify runs. Only the main actor uses it.
    private static var iconCache: [String: NSImage] = [:]

    static func cachedIcon(forPath path: String) -> NSImage {
        if let existing = iconCache[path] {
            return existing
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        iconCache[path] = img
        return img
    }

    /// The path whose icon stands for `node`: the system folders by their names, anything else by its own path.
    static func iconPath(for node: StorageMapNode) -> String {
        switch node.name {
        case "Users": return "/Users"
        case "System": return "/System"
        case "Applications": return "/Applications"
        case "Library": return "/Library"
        case "private", "usr", "opt", "bin", "sbin": return "/usr"
        default: return node.url.path
        }
    }

    var body: some View {
        if node.isSmallerCluster {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: size * 0.42, height: size * 0.42)
                    .offset(x: -size * 0.08, y: size * 0.08)
                Circle()
                    .fill(Color.white.opacity(0.55))
                    .frame(width: size * 0.18, height: size * 0.18)
                    .offset(x: size * 0.18, y: -size * 0.16)
            }
            .frame(width: size, height: size * 0.82)
        } else {
            Image(nsImage: Self.cachedIcon(forPath: Self.iconPath(for: node)))
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size * 0.86)
        }
    }
}

// MARK: - Individual Non-Overlapping Storage Map Bubble Sphere + Top-Left Tick Badge

struct StorageMapPackedBubbleOrb: View {
    let node: StorageMapNode
    let diameter: CGFloat
    let isHovered: Bool
    let isSelected: Bool
    let canSelect: Bool
    let onToggleSelect: () -> Void
    let onDrillDown: () -> Void

    var body: some View {
        let radius = diameter * 0.5
        let badgeOffset = radius * 0.7071  // Exact 10:30 top-left rim of the circle
        let containerSize = diameter + 28.0
        let orbCenter = CGPoint(x: containerSize * 0.5, y: containerSize * 0.5)
        let badgeCenter = CGPoint(x: orbCenter.x - badgeOffset, y: orbCenter.y - badgeOffset)

        ZStack {
            // 1. Hover Outer Translucent Aura Band + Top-Left 10:30 Circular Badge Ear
            if isHovered && canSelect {
                // Translucent outer ring band around the bubble
                Circle()
                    .fill(
                        isSelected
                            ? Palette.hex(0x642288).opacity(0.62)
                            : Palette.hex(0x522494).opacity(0.55)
                    )
                    .frame(width: diameter + 12, height: diameter + 12)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isSelected
                                    ? Palette.hex(0xFF78EA).opacity(0.95)
                                    : Palette.hex(0xC6A2FF).opacity(0.80),
                                lineWidth: 1.5
                            )
                    )

                // Top-Left 10:30 Circular Badge Base
                Circle()
                    .fill(
                        isSelected
                            ? Palette.hex(0x581E84).opacity(0.96)
                            : Palette.hex(0x4E2084).opacity(0.96)
                    )
                    .frame(width: 32, height: 32)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isSelected
                                    ? Palette.hex(0xFF78EA).opacity(0.85)
                                    : Palette.hex(0xC6A2FF).opacity(0.75),
                                lineWidth: 1.4
                            )
                    )
                    .offset(x: -badgeOffset, y: -badgeOffset)
            }

            // 2. Main Bubble Sphere:
            // - When selected (ticked): rich plum-magenta radial gradient + crisp pink rim (#FF72EA), even when not hovered
            // - When unselected: luminous royal indigo center with lavender-violet inner rim
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.black.opacity(0.30),
                                Color.clear,
                            ],
                            center: .center,
                            startRadius: diameter * 0.46,
                            endRadius: diameter * 0.54
                        )
                    )
                    .frame(width: diameter * 1.08, height: diameter * 1.08)
                    .offset(y: 4)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: isSelected
                                ? [
                                    Palette.hex(0x34115C).opacity(0.97),
                                    Palette.hex(0x6C1A82).opacity(0.97),
                                    Palette.hex(0xAC2DA2).opacity(0.99),
                                ]
                                : [
                                    Palette.hex(0x2C175E).opacity(0.95),
                                    Palette.hex(0x412386).opacity(0.95),
                                    Palette.hex(isHovered ? 0x8E64F4 : 0x764CE2).opacity(isHovered ? 0.98 : 0.94),
                                ],
                            center: .center,
                            startRadius: diameter * 0.10,
                            endRadius: diameter * 0.50
                        )
                    )
                    .frame(width: diameter, height: diameter)

                // Main Bubble Rim Stroke
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: isSelected
                                ? [Palette.hex(0xFF78EA), Palette.hex(0xF058D8)]
                                : (isHovered
                                    ? [Color.white.opacity(0.95), Palette.hex(0xE0C0FF)]
                                    : [Palette.hex(0xBA94FF).opacity(0.88), Palette.hex(0x885CE8).opacity(0.70)]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isSelected ? 1.7 : (isHovered ? 1.6 : 1.2)
                    )
                    .frame(width: diameter, height: diameter)

                // Adaptive Interior Content
                bubbleInteriorContent
            }
            .frame(width: diameter, height: diameter)

            // 3. Top-Left 10:30 Rounded-Square Checkbox Inside the Badge
            if isHovered && canSelect {
                ZStack {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Palette.hex(0xA874E8))
                            .frame(width: 15, height: 15)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .black))
                            .foregroundColor(Palette.hex(0x360C60))
                    } else {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Palette.hex(0xD6B8FF), lineWidth: 1.5)
                            .frame(width: 15, height: 15)
                    }
                }
                .offset(x: -badgeOffset, y: -badgeOffset)
                .zIndex(20)
                .allowsHitTesting(false)
            }
        }
        .frame(width: containerSize, height: containerSize)
        .contentShape(Circle())
        .gesture(
            SpatialTapGesture(coordinateSpace: .local)
                .onEnded { value in
                    // Check if tap landed on the top-left 10:30 tick badge first (22pt hit radius)
                    if canSelect && hypot(value.location.x - badgeCenter.x, value.location.y - badgeCenter.y) <= 22.0 {
                        onToggleSelect()
                        return
                    }
                    // Otherwise, if tap landed inside the bubble sphere, drill down (or toggle leaf selection)
                    if hypot(value.location.x - orbCenter.x, value.location.y - orbCenter.y) <= radius + 6.0 {
                        onDrillDown()
                    }
                }
        )
    }

    @ViewBuilder
    private var bubbleInteriorContent: some View {
        if node.isSmallerCluster {
            StorageMapNativeFolderIcon(node: node, size: 26)
        } else if diameter >= 210 {
            // Dominant Hero Bubble ("Users 278 GB", "Personal 75.9 GB")
            VStack(spacing: 3) {
                StorageMapNativeFolderIcon(node: node, size: min(104, diameter * 0.38))
                    .padding(.bottom, 5)

                Text(verbatim: node.shownName)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .frame(maxWidth: diameter - 24)

                Text(formatOrbBytes(node.sizeBytes))
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundColor(.white)
            }
        } else if diameter >= 114 {
            // Large Bubbles ("System 23 GB", "private 37.7 GB", "Company 15.1 GB", "source code 4.9 GB")
            VStack(spacing: 2) {
                StorageMapNativeFolderIcon(node: node, size: min(62, diameter * 0.37))
                    .padding(.bottom, 2)

                Text(verbatim: node.shownName)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .frame(maxWidth: diameter - 16)

                Text(formatOrbBytes(node.sizeBytes))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Color.white.opacity(0.95))
            }
        } else if diameter >= 78 {
            // Medium Bubble ("Library")
            VStack(spacing: 2) {
                StorageMapNativeFolderIcon(node: node, size: 34)

                Text(verbatim: node.shownName)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .frame(maxWidth: diameter - 10)
            }
        } else {
            // Small Bubbles ("usr", "opt", "bin", "sbin", "tmp") — Folder/File Icon Centered!
            StorageMapNativeFolderIcon(node: node, size: diameter >= 66 ? 32 : 25)
        }
    }

    private func formatOrbBytes(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 100.0 {
            return "\(Int(round(gb))) GB"
        } else if gb >= 1.0 {
            let r1 = (gb * 10).rounded() / 10
            if r1.truncatingRemainder(dividingBy: 1) == 0 {
                return "\(Int(r1)) GB"
            }
            return String(format: "%.1f GB", locale: .current, r1)
        }
        let mb = Double(bytes) / 1_000_000.0
        if mb >= 1.0 {
            return String(format: "%.1f MB", locale: .current, mb)
        }
        let kb = max(1, Int(Double(bytes) / 1_000.0))
        return "\(kb) KB"
    }
}

// MARK: - Frosted Speech-Bubble Hover Tooltip Card

nonisolated private struct StorageMapHorizontalBubbleShape: Shape {
    var cornerRadius: CGFloat = 11
    var arrowWidth: CGFloat = 7
    var arrowHeight: CGFloat = 13
    var arrowOnRight: Bool = false

    func path(in rect: CGRect) -> Path {
        let bodyMinX = arrowOnRight ? rect.minX : rect.minX + arrowWidth
        let bodyMaxX = arrowOnRight ? rect.maxX - arrowWidth : rect.maxX
        let bodyRect = CGRect(x: bodyMinX, y: rect.minY, width: bodyMaxX - bodyMinX, height: rect.height)
        let r = min(cornerRadius, bodyRect.width * 0.5, bodyRect.height * 0.5)
        let midY = bodyRect.midY

        var p = Path()
        p.move(to: CGPoint(x: bodyRect.minX + r, y: bodyRect.minY))
        p.addLine(to: CGPoint(x: bodyRect.maxX - r, y: bodyRect.minY))
        p.addArc(
            center: CGPoint(x: bodyRect.maxX - r, y: bodyRect.minY + r), radius: r, startAngle: .degrees(-90),
            endAngle: .degrees(0), clockwise: false)

        if arrowOnRight {
            p.addLine(to: CGPoint(x: bodyRect.maxX, y: midY - arrowHeight * 0.5))
            p.addLine(to: CGPoint(x: rect.maxX, y: midY))
            p.addLine(to: CGPoint(x: bodyRect.maxX, y: midY + arrowHeight * 0.5))
        }

        p.addLine(to: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY - r))
        p.addArc(
            center: CGPoint(x: bodyRect.maxX - r, y: bodyRect.maxY - r), radius: r, startAngle: .degrees(0),
            endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: bodyRect.minX + r, y: bodyRect.maxY))
        p.addArc(
            center: CGPoint(x: bodyRect.minX + r, y: bodyRect.maxY - r), radius: r, startAngle: .degrees(90),
            endAngle: .degrees(180), clockwise: false)

        if !arrowOnRight {
            p.addLine(to: CGPoint(x: bodyRect.minX, y: midY + arrowHeight * 0.5))
            p.addLine(to: CGPoint(x: rect.minX, y: midY))
            p.addLine(to: CGPoint(x: bodyRect.minX, y: midY - arrowHeight * 0.5))
        }

        p.addLine(to: CGPoint(x: bodyRect.minX, y: bodyRect.minY + r))
        p.addArc(
            center: CGPoint(x: bodyRect.minX + r, y: bodyRect.minY + r), radius: r, startAngle: .degrees(180),
            endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

struct StorageMapHoverTooltipCard: View {
    let node: StorageMapNode
    let arrowOnRight: Bool
    let formattedSize: String
    let formattedItems: String

    var body: some View {
        let shape = StorageMapHorizontalBubbleShape(
            cornerRadius: 11,
            arrowWidth: 7,
            arrowHeight: 13,
            arrowOnRight: arrowOnRight
        )

        VStack(alignment: .leading, spacing: 3.5) {
            Text(verbatim: node.shownName)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)

            Text(node.subtitleKind.translated)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(
                    node.subtitleKind.contains("System")
                        ? Color(red: 0.91, green: 0.66, blue: 0.23)
                        : Color.white.opacity(0.75)
                )
                .lineLimit(1)

            Text("Size: \(formattedSize)  |  \(formattedItems)")
                .font(.system(size: 11, weight: .regular))
                .foregroundColor(Color.white.opacity(0.76))
                .lineLimit(1)

            Text("Modified: \(node.modifiedDateString.translated)")
                .font(.system(size: 11, weight: .regular))
                .foregroundColor(Color.white.opacity(0.76))
                .lineLimit(1)
        }
        .padding(.leading, arrowOnRight ? 14 : 21)
        .padding(.trailing, arrowOnRight ? 21 : 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            shape.fill(Color(red: 0.14, green: 0.09, blue: 0.25).opacity(0.94))
        )
        .overlay(
            shape.stroke(Color.white.opacity(0.22), lineWidth: 1)
        )
    }
}

extension StorageMapNode {
    /// The name a view shows: a Smaller items cluster's name is Clarify's words, in the interface's language; any
    /// other node keeps its file's or folder's own name.
    var shownName: String {
        isSmallerCluster ? name.translated : name
    }
}
