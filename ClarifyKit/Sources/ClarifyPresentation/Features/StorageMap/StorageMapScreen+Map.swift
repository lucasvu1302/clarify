import AppKit
import ClarifyDomain
import SwiftUI

extension StorageMapScreen {
    // MARK: - Stage 3: Storage Map + 362pt Left Inspector

    @ViewBuilder
    var mapSplitContent: some View {
        if let current = activeNode {
            // The nodes change in place; reading the tree's revision draws the map again when they do.
            let _ = treeRevision
            // Read when the scan started or a removal ended; a volume it could not read has no footer.
            let metrics = volumeMetrics

            VStack(spacing: 0) {
                // 1. Top Window Header Bar: "↺ Start Over" on left, "Storage Map" centered in window
                ZStack {
                    HStack {
                        Button {
                            guard !isRemoving else { return }
                            cancelFolderLoad()
                            onResultsStateChanged?(false)
                            withAnimation(.easeInOut(duration: 0.22)) {
                                stage = .intro
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 12, weight: .semibold))
                                Text("Start Over")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .foregroundColor(Color.white.opacity(0.88))
                        }
                        .buttonStyle(.plain)

                        Spacer()
                    }

                    Text("Storage Map")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.90))
                        .offset(x: -34)  // Center relative to full 1200pt window (68pt collapsed sidebar / 2)
                }
                .padding(.horizontal, 18)
                .padding(.top, 11)
                .padding(.bottom, 10)

                // 2. Full-Width Rounded Breadcrumb Bar (< > on left, centered Macintosh HD / path)
                topBreadcrumbBar(for: current)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)

                // 3. Main Content Split: 362pt Left Inspector Card + Right Non-Overlapping Bubble Packing Map
                HStack(alignment: .top, spacing: 0) {
                    // Left Column
                    VStack(alignment: .leading, spacing: 14) {
                        leftDirectoryInspectorCard(for: current)
                            .frame(width: 362)
                            .frame(maxHeight: .infinity)

                        if let metrics {
                            bottomDiskUsageFooter(metrics: metrics)
                                .frame(width: 362)
                        }
                    }

                    // Right Area: 10 Non-Overlapping Packed Bubbles + Hover Tooltip + Bottom Action Bar
                    VStack(spacing: 0) {
                        rightPackedBubbleCanvas(for: current)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        bottomSelectionActionBar(for: current)
                            .padding(.leading, 20)
                            .padding(.trailing, 4)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
    }

    // MARK: - Full-Width Top Breadcrumb Bar

    func topBreadcrumbBar(for current: StorageMapNode) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                )

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        guard navigation.canGoBack else { return }
                        navigation.goBack()
                        resetForNavigation(origin: nil)
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(navigation.stack.count > 1 ? 0.14 : 0.06))
                                .frame(width: 22, height: 22)
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Color.white.opacity(navigation.stack.count > 1 ? 0.90 : 0.30))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(navigation.stack.count <= 1)

                    Button {
                        guard navigation.canGoForward else { return }
                        navigation.goForward()
                        resetForNavigation(origin: nil)
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(!navigation.forward.isEmpty ? 0.14 : 0.06))
                                .frame(width: 22, height: 22)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Color.white.opacity(!navigation.forward.isEmpty ? 0.90 : 0.30))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(navigation.forward.isEmpty)
                }
                .padding(.leading, 10)

                Spacer()
            }

            // Centered Current Node / Breadcrumb Trail
            HStack(spacing: 6) {
                ForEach(Array(navigation.stack.enumerated()), id: \.element.id) { idx, node in
                    if idx > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Color.white.opacity(0.40))
                    }
                    Button {
                        guard navigation.canJump(to: idx) else { return }
                        navigation.jump(to: idx)
                        resetForNavigation(origin: nil)
                    } label: {
                        HStack(spacing: 6) {
                            if node.url.path == "/" {
                                Image(nsImage: StorageMapNativeFolderIcon.cachedIcon(forPath: "/"))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 15, height: 15)
                            } else {
                                StorageMapNativeFolderIcon(node: node, size: 16)
                            }
                            Text(verbatim: node.shownName)
                                .font(
                                    .system(
                                        size: 12.5, weight: idx == navigation.stack.count - 1 ? .semibold : .regular)
                                )
                                .foregroundColor(Color.white.opacity(idx == navigation.stack.count - 1 ? 0.95 : 0.65))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: 36)
    }

    // MARK: - 362pt Left Directory Inspector Card (Synced with Bubble Hover & Click!)

    func leftDirectoryInspectorCard(for current: StorageMapNode) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Card Top Header: Drive/Folder Icon + Name + "402 GB | 4M items"
            HStack(spacing: 12) {
                if current.url.path == "/" {
                    Image(nsImage: StorageMapNativeFolderIcon.cachedIcon(forPath: "/"))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 34, height: 34)
                } else {
                    StorageMapNativeFolderIcon(node: current, size: 36)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: current.shownName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(formatStorageMapBytes(current.sizeBytes))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color.white.opacity(0.68))
                        Text("|")
                            .font(.system(size: 11))
                            .foregroundColor(Color.white.opacity(0.32))
                        (current.itemCount == 1
                            ? Text(verbatim: ThemeStyle.itemCount(1))
                            : Text("\(formatItemCount(current.itemCount)) items"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color.white.opacity(0.68))
                    }
                }

                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 12)

            // Single-Chevron "Select: None ⌄" / "Select: Manually ⌄" Row
            HStack(spacing: 5) {
                Text("Select:")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)

                Button {
                    showingSelectMenu.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(selectedNodeIDs.isEmpty ? "None" : "Manually")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundColor(Color.white.opacity(0.75))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(Color.white.opacity(0.65))
                    }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showingSelectMenu, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Button("Select All") {
                            selectedNodeIDs = Set(
                                current.children.filter { !isSystemProtected(node: $0) && !$0.isSmallerCluster }.map(
                                    \.id))
                            showingSelectMenu = false
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)

                        Button("None") {
                            selectedNodeIDs.removeAll()
                            showingSelectMenu = false
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                    }
                    .padding(6)
                }

                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 8)

            // All 10 Folder Rows Fit Cleanly Without Clipping or Scroll Thrashing
            ScrollView(showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(current.children) { child in
                        let isHovered = hoveredNodeID == child.id
                        let isSelected = selectedNodeIDs.contains(child.id)
                        let protectedItem = isSystemProtected(node: child)

                        HStack(spacing: 11) {
                            if child.isSmallerCluster {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(Color.white.opacity(0.68))
                                    .frame(width: 15, height: 15)
                            } else if protectedItem {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color.white.opacity(isHovered ? 0.24 : 0.15))
                                        .frame(width: 15, height: 15)
                                    Text("i")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(Color.white.opacity(0.90))
                                }
                                .frame(width: 15, height: 15)
                            } else {
                                // Clarify Rounded-Square Checkbox
                                Button {
                                    toggleSelection(for: child)
                                } label: {
                                    ZStack {
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(Color.white)
                                                .frame(width: 15, height: 15)
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 9, weight: .black))
                                                .foregroundColor(Palette.hex(0x461578))
                                        } else {
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .strokeBorder(
                                                    Color.white.opacity(isHovered ? 0.65 : 0.36), lineWidth: 1.3
                                                )
                                                .frame(width: 15, height: 15)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }

                            // Cached Genuine macOS Folder / Cluster Icon
                            StorageMapNativeFolderIcon(node: child, size: 24)
                                .opacity(child.name.hasPrefix(".") && !isHovered && !isSelected ? 0.58 : 1.0)

                            // Bold Folder Name, with why the last removal left it when it did
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: child.shownName)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                if let note = removalNotes[child.id] {
                                    Text(verbatim: note)
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color.white.opacity(0.72))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            Spacer(minLength: 8)

                            // Right-Aligned Size
                            Text(formatStorageMapBytes(child.sizeBytes))
                                .font(.system(size: 12, weight: isHovered || isSelected ? .bold : .medium))
                                .foregroundColor(isHovered || isSelected ? .white : Color.white.opacity(0.76))
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .frame(minHeight: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isHovered ? Color.white.opacity(0.15) : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .onHover { hovering in
                            if hovering {
                                if hoveredNodeID != child.id {
                                    hoveredNodeID = child.id
                                }
                            } else if hoveredNodeID == child.id {
                                hoveredNodeID = nil
                            }
                        }
                        .onTapGesture {
                            handleNodeClick(child)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
    }

    func isSystemProtected(node: StorageMapNode) -> Bool {
        Self.isSystemProtected(node)
    }

    /// Whether `node` is a folder no one may select (`StorageMapSelectionPolicy`).
    static func isSystemProtected(_ node: StorageMapNode) -> Bool {
        StorageMapSelectionPolicy.isSystemProtected(url: node.url, name: node.name)
    }

    // MARK: - Bottom-Left Disk Usage Footer ("Macintosh HD   361 GB of 494 GB used")

    /// The share of the volume in use that the footer's bar fills, as it is: never held above empty or below full.
    static func usedFraction(of metrics: VolumeMetrics) -> CGFloat {
        guard metrics.totalBytes > 0 else { return 0 }
        return min(max(CGFloat(metrics.usedBytes) / CGFloat(metrics.totalBytes), 0), 1)
    }

    func bottomDiskUsageFooter(metrics: VolumeMetrics) -> some View {
        let usedGB = Int(Double(metrics.usedBytes) / 1_000_000_000.0)
        let totalGB = Int(Double(metrics.totalBytes) / 1_000_000_000.0)
        let usedFraction = Self.usedFraction(of: metrics)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(metrics.volumeName)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Text("\(usedGB) GB of \(totalGB) GB used")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.80))
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 6)

                    Capsule()
                        .fill(Color(red: 0.45, green: 0.31, blue: 0.68))
                        .frame(width: geo.size.width * min(usedFraction + 0.06, 0.96), height: 6)

                    Capsule()
                        .fill(Color.white)
                        .frame(width: geo.size.width * usedFraction, height: 6)
                }
            }
            .frame(height: 6)
        }
    }

    // MARK: - Right Area: Dynamic Proportional Non-Overlapping Packed Bubbles + Bloom Drill-Down Animation

    func rightPackedBubbleCanvas(for current: StorageMapNode) -> some View {
        let visibleNodes = Array(current.children.prefix(10))

        return GeometryReader { geo in
            let packed = StorageMapBubbleLayout.layout(
                for: current, nodes: visibleNodes, in: geo.size, scanSeed: scanLayoutSeed)
            let hoveredBubble = packed.first(where: { $0.id == hoveredNodeID })
            let origin = clusterZoomOrigin ?? CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
            let p = clusterAnimProgress

            ZStack {
                // 1. All Non-Overlapping Proportional Bubble Orbs with Radial Drill-Down Bloom Animation
                // IMPORTANT: .frame, .contentShape(Circle()), and .onTapGesture MUST be applied BEFORE .position(...)
                // so no bubble creates a full-canvas hit box that blocks hovering/clicking on the other bubbles!
                ForEach(packed) { item in
                    let isHovered = hoveredNodeID == item.id
                    let isSelected = selectedNodeIDs.contains(item.id)
                    let canSelect = !item.node.isSmallerCluster && !isSystemProtected(node: item.node)
                    let diameter = item.radius * 2.0
                    let animCenter = CGPoint(
                        x: origin.x + (item.center.x - origin.x) * p,
                        y: origin.y + (item.center.y - origin.y) * p
                    )
                    let animScale = max(0.18, 0.18 + 0.82 * p)

                    StorageMapPackedBubbleOrb(
                        node: item.node,
                        diameter: diameter,
                        isHovered: isHovered,
                        isSelected: isSelected,
                        canSelect: canSelect,
                        onToggleSelect: {
                            toggleSelection(for: item.node)
                        },
                        onDrillDown: {
                            handleNodeClick(item.node, origin: item.center)
                        }
                    )
                    .frame(width: diameter + 28, height: diameter + 28)
                    .scaleEffect(animScale)
                    .opacity(Double(min(1.0, max(0.0, p * 1.35))))
                    .position(animCenter)
                }

                // 2. Floating Frosted Speech-Bubble Hover Tooltip Card
                if p > 0.85, let hovered = hoveredBubble {
                    let tooltipWidth: CGFloat = 250
                    let tooltipHeight: CGFloat = 92
                    // Place tooltip immediately at the right rim of the bubble unless near right canvas edge
                    let showOnLeft = (hovered.center.x + hovered.radius + tooltipWidth + 14) > geo.size.width
                    let anchorX: CGFloat =
                        hovered.radius > 105
                        ? hovered.center.x + 16
                        : (showOnLeft ? hovered.center.x - hovered.radius - 3 : hovered.center.x + hovered.radius + 3)
                    let posX = showOnLeft ? anchorX - tooltipWidth * 0.5 : anchorX + tooltipWidth * 0.5
                    let posY = min(
                        max(hovered.center.y, tooltipHeight * 0.5 + 8), geo.size.height - tooltipHeight * 0.5 - 8)

                    StorageMapHoverTooltipCard(
                        node: hovered.node,
                        arrowOnRight: showOnLeft,
                        formattedSize: formatStorageMapBytes(hovered.node.sizeBytes),
                        formattedItems: "\(formatItemCount(hovered.node.itemCount)) items"
                    )
                    .frame(width: tooltipWidth, height: tooltipHeight)
                    .position(x: posX, y: posY)
                    .zIndex(200)
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    if let hit = packed.first(where: { item in
                        if hypot(location.x - item.center.x, location.y - item.center.y) <= item.radius + 6.0 {
                            return true
                        }
                        // Also include the top-left 10:30 checkbox badge area so moving the cursor onto the checkbox keeps the bubble hovered
                        let badgeOffset = item.radius * 0.7071
                        let badgeCenter = CGPoint(x: item.center.x - badgeOffset, y: item.center.y - badgeOffset)
                        return hypot(location.x - badgeCenter.x, location.y - badgeCenter.y) <= 20.0
                    }) {
                        if hoveredNodeID != hit.id {
                            hoveredNodeID = hit.id
                        }
                    } else if hoveredNodeID != nil {
                        hoveredNodeID = nil
                    }
                case .ended:
                    if hoveredNodeID != nil {
                        hoveredNodeID = nil
                    }
                }
            }
        }
    }

    /// Dynamic Proportional & Seeded Organic Circle-Packing Engine (1:1 Clarify ClarifyStorageMapUI behavior):
    /// - Computes bubble radii strictly proportional to actual node byte sizes (so 4.6 GB & 4.3 GB have nearly identical large radii).
    /// - Packs circles organically around the cluster center using tangent pair intersections + seeded angular placement with zero overlap.
    // MARK: - Bottom-Right Footer: "(i) 55 Items selected | 258 KB" + Hot-Pink "Review and Remove"

    func bottomSelectionActionBar(for current: StorageMapNode) -> some View {
        let selectedNodes = current.children.filter { selectedNodeIDs.contains($0.id) }
        let totalSelectedItems = selectedNodes.reduce(0) { $0 + max($1.itemCount, 1) }
        let bytes = selectedTotalBytes
        let hasSelection = !selectedNodeIDs.isEmpty

        return HStack {
            Spacer()

            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 16, height: 16)
                    Text("i")
                        .font(.system(size: 10, weight: .bold, design: .serif))
                        .foregroundColor(.white)
                }

                Text(
                    !hasSelection
                        ? "No Items selected"
                        : "\(formatItemCount(totalSelectedItems)) \((totalSelectedItems == 1 ? "Item" : "Items").translated) selected"
                )
                .font(.system(size: 12.5, weight: .bold))
                .foregroundColor(.white)

                Text("|")
                    .font(.system(size: 12))
                    .foregroundColor(Color.white.opacity(0.32))

                Text(!hasSelection ? "0 KB" : formatStorageMapBytes(bytes))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.78))
            }

            Spacer()

            Button {
                guard hasSelection, !isRemoving else { return }
                let idsToRemove = selectedNodeIDs
                let nodesToRemove = current.children.filter { idsToRemove.contains($0.id) }
                let urlsToRemove = nodesToRemove.map(\.url)
                let ancestors = Array(navigation.stack.dropLast())
                isRemoving = true
                Task {
                    let outcomes = await engine.removeItems(at: urlsToRemove)
                    await MainActor.run {
                        // Only what the engine moved leaves the map; the rest stays selected, each with why.
                        let result = changeTree {
                            Self.applyRemoval(of: nodesToRemove, outcomes: outcomes, to: current, under: ancestors)
                        }
                        cleanedBytes = result.freedBytes
                        movedCount = result.movedIDs.count
                        removalNotes = result.notes
                        keptBytes = result.keptBytes
                        selectedNodeIDs.subtract(result.movedIDs)
                        isRemoving = false
                        volumeMetrics = engine.queryVolumeMetrics()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            stage = .completed
                        }
                    }
                }
            } label: {
                Text("Review and Remove")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(hasSelection ? .white : Color.white.opacity(0.45))
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                hasSelection
                                    ? LinearGradient(
                                        colors: [Palette.hex(0xFF28B8), Palette.hex(0xD4149A)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    : LinearGradient(
                                        colors: [
                                            Palette.hex(0x5E1968).opacity(0.72), Palette.hex(0x4B1454).opacity(0.72),
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                hasSelection
                                    ? Palette.hex(0xFF94E2).opacity(0.85)
                                    : Color.white.opacity(0.08),
                                lineWidth: hasSelection ? 1.2 : 1.0
                            )
                    )
                    .shadow(
                        color: hasSelection ? Palette.hex(0xFF28B8).opacity(0.42) : Color.clear,
                        radius: 10,
                        x: 0,
                        y: 3
                    )
            }
            .buttonStyle(.plain)
            .disabled(!hasSelection)
        }
    }
}
