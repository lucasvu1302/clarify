import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Quick Tools Hub View

public struct QuickToolsScreen: View {
    public let onSelectSection: (NavigationSection) -> Void

    @State private var searchText: String = ""
    @State private var hoveredToolID: String? = nil
    @State private var favoriteIDs: Set<String> = []

    public init(onSelectSection: @escaping (NavigationSection) -> Void) {
        self.onSelectSection = onSelectSection
    }

    /// A screen that opens with these favorites and this search, for the tests.
    init(
        onSelectSection: @escaping (NavigationSection) -> Void, favoriteIDs: Set<String>, searchText: String = ""
    ) {
        self.onSelectSection = onSelectSection
        _favoriteIDs = State(initialValue: favoriteIDs)
        _searchText = State(initialValue: searchText)
    }

    struct ToolCardSpec: Identifiable {
        let id: String
        let title: String
        let description: String
        let fallbackSymbol: String
        let fallbackTint: Color
        let badge: String?
        /// The screen the tool's button opens, where the work is done.
        let target: NavigationSection

        /// The button's title: the screen it opens.
        var actionTitle: String {
            switch target {
            case .junkSweep: return "Open Junk Sweep"
            case .security: return "Open Security"
            case .upkeep: return "Open Upkeep"
            case .apps: return "Open Apps"
            case .fileReview: return "Open File Review"
            default: return "Open"
            }
        }
    }

    /// The tools, in the order the screen lists them, made once for every screen.
    static let tools: [ToolCardSpec] = [
        // Row 1
        ToolCardSpec(
            id: "ai_files",
            title: "AI Files",
            description: "See the caches, logs and local models AI tools keep, and move what you pick to the Trash.",
            fallbackSymbol: "sparkles.rectangle.stack.fill",
            fallbackTint: Palette.hex(0x36B846),
            badge: "New",
            target: .junkSweep
        ),

        // Row 2: App Leftovers, App Updater, Application Permissions
        ToolCardSpec(
            id: "app_leftovers",
            title: "App Leftovers",
            description: "Find the files that apps you already removed left behind.",
            fallbackSymbol: "puzzlepiece.extension.fill",
            fallbackTint: Palette.hex(0x2490FA),
            badge: nil,
            target: .apps
        ),
        ToolCardSpec(
            id: "app_updater",
            title: "App Updater",
            description: "See which of your apps have an update.",
            fallbackSymbol: "arrow.up.circle.fill",
            fallbackTint: Palette.hex(0x2490FA),
            badge: nil,
            target: .apps
        ),
        ToolCardSpec(
            id: "app_permissions",
            title: "Application Permissions",
            description: "See which apps can ask for the camera or the microphone, and choose in Privacy & Security.",
            fallbackSymbol: "lock.shield.fill",
            fallbackTint: Palette.hex(0xEC32B8),
            badge: nil,
            target: .security
        ),

        // Row 3: Background Items, Downloads, Duplicates
        ToolCardSpec(
            id: "background_items",
            title: "Background Items",
            description: "See the agents and services that start with your Mac, and turn off the ones you don’t need.",
            fallbackSymbol: "gearshape.2.fill",
            fallbackTint: Palette.hex(0xF57E20),
            badge: nil,
            target: .upkeep
        ),
        ToolCardSpec(
            id: "downloads",
            title: "Downloads",
            description: "Review the installers, archives and other files in Downloads.",
            fallbackSymbol: "arrow.down.circle.fill",
            fallbackTint: Palette.hex(0x28B5B5),
            badge: nil,
            target: .fileReview
        ),
        ToolCardSpec(
            id: "duplicates",
            title: "Duplicates",
            description: "See files with exactly the same content, and choose which copies go to the Trash.",
            fallbackSymbol: "doc.on.doc.fill",
            fallbackTint: Palette.hex(0x28B5B5),
            badge: nil,
            target: .fileReview
        ),

        // Row 4: Large Unopened Files, Login Items
        ToolCardSpec(
            id: "large_unopened_files",
            title: "Large Unopened Files",
            description: "See large files that have gone unopened, and move the ones you pick to the Trash.",
            fallbackSymbol: "folder.fill",
            fallbackTint: Palette.hex(0x28B5B5),
            badge: nil,
            target: .fileReview
        ),
        ToolCardSpec(
            id: "login_items",
            title: "Login Items",
            description: "See which apps open when you log in, and change them in System Settings.",
            fallbackSymbol: "power.circle.fill",
            fallbackTint: Palette.hex(0xF57E20),
            badge: nil,
            target: .upkeep
        ),

        // Row 5: Maintenance Tasks, Malware Finder, Privacy Items
        ToolCardSpec(
            id: "maintenance_tasks",
            title: "Maintenance Tasks",
            description: "Flush the DNS cache, reindex Spotlight and compact Mail's message index.",
            fallbackSymbol: "wrench.and.screwdriver.fill",
            fallbackTint: Palette.hex(0xF57E20),
            badge: nil,
            target: .upkeep
        ),
        ToolCardSpec(
            id: "malware_finder",
            title: "Malware Finder",
            description: "Check launch items and app signatures for threats.",
            fallbackSymbol: "ant.circle.fill",
            fallbackTint: Palette.hex(0xEC32B8),
            badge: nil,
            target: .security
        ),
        ToolCardSpec(
            id: "privacy_items",
            title: "Privacy Items",
            description: "Count Safari's and Chrome's traces, and clear the Recent Items lists.",
            fallbackSymbol: "eye.slash.circle.fill",
            fallbackTint: Palette.hex(0xEC32B8),
            badge: nil,
            target: .security
        ),

        // Row 6: Look-alike Photos, Junk Files
        ToolCardSpec(
            id: "lookalike_photos",
            title: "Look-alike Photos",
            description: "Compare look-alike photos and keep the ones you want.",
            fallbackSymbol: "photo.on.rectangle.angled",
            fallbackTint: Palette.hex(0x28B5B5),
            badge: nil,
            target: .fileReview
        ),
        ToolCardSpec(
            id: "junk_files",
            title: "Junk Files",
            description: "Find caches, logs and other junk that macOS and your apps leave behind.",
            fallbackSymbol: "internaldrive.fill",
            fallbackTint: Palette.hex(0x36B846),
            badge: nil,
            target: .junkSweep
        ),

        // Row 7: Trash Folders, Uninstaller, Xcode Data
        ToolCardSpec(
            id: "trash_folders",
            title: "Trash Folders",
            description: "See how much space the Trash takes, and open it in Finder to empty it.",
            fallbackSymbol: "trash.fill",
            fallbackTint: Palette.hex(0x36B846),
            badge: nil,
            target: .junkSweep
        ),
        ToolCardSpec(
            id: "uninstaller",
            title: "Uninstaller",
            description: "Remove apps together with the support files they keep.",
            fallbackSymbol: "xmark.app.fill",
            fallbackTint: Palette.hex(0x2490FA),
            badge: nil,
            target: .apps
        ),
        ToolCardSpec(
            id: "xcode_data",
            title: "Xcode Data",
            description: "Clean up DerivedData, archives, simulator caches and other caches Xcode leaves behind.",
            fallbackSymbol: "hammer.fill",
            fallbackTint: Palette.hex(0x36B846),
            badge: nil,
            target: .junkSweep
        ),
    ]

    /// The tools whose title or description, as `translate` shows it, contains `searchText`, all of them when it is
    /// empty, split into the favorites and the rest, each in the tools' order.
    static func sections(
        favorites: Set<String>, searchText: String, translate: (String) -> String = { $0.translated }
    ) -> (favorites: [ToolCardSpec], others: [ToolCardSpec]) {
        var favoriteTools: [ToolCardSpec] = []
        var others: [ToolCardSpec] = []
        for tool in tools
        where searchText.isEmpty || translate(tool.title).localizedCaseInsensitiveContains(searchText)
            || translate(tool.description).localizedCaseInsensitiveContains(searchText)
        {
            if favorites.contains(tool.id) {
                favoriteTools.append(tool)
            } else {
                others.append(tool)
            }
        }
        return (favoriteTools, others)
    }

    private let gridColumns: [GridItem] = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    public var body: some View {
        ZStack(alignment: .top) {
            // 3-Column Scrollable Grid (scrolls cleanly beneath the top header bar)
            ScrollView(showsIndicators: false) {
                let sections = Self.sections(favorites: favoriteIDs, searchText: searchText)
                let favs = sections.favorites
                let others = sections.others

                VStack(alignment: .leading, spacing: 18) {
                    if !favs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Favorites")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Color.white.opacity(0.75))
                            LazyVGrid(columns: gridColumns, spacing: 16) {
                                ForEach(favs) { tool in
                                    toolCardView(for: tool)
                                }
                            }
                        }
                    }

                    LazyVGrid(columns: gridColumns, spacing: 16) {
                        ForEach(others) { tool in
                            toolCardView(for: tool)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 56)
                .padding(.bottom, 28)
            }

            // Floating Top Bar: "Quick Tools" on left + Search on right
            HStack {
                Text("Quick Tools")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)

                Spacer()

                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.55))
                    TextField("Search...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundColor(.white)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(Color.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(width: 172, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                )
            }
            .padding(.horizontal, 28)
            .padding(.top, 14)
            .padding(.bottom, 10)
        }
        .onReceive(NotificationCenter.default.publisher(for: ShowcaseViewPose.quickToolsShowcaseNotification)) { note in
            guard ShowcaseLaunchMode.isActive, let payload = note.object as? ShowcaseViewPose.QuickToolsState else {
                return
            }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                favoriteIDs = payload.favorites
                searchText = payload.searchText
            }
        }
    }

    private func toolCardView(for tool: ToolCardSpec) -> some View {
        let isFav = favoriteIDs.contains(tool.id)
        let isHovered = hoveredToolID == tool.id

        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 10) {
                // Top Row: Squircle Category Icon (40x40) + Star Favorite Button
                HStack(alignment: .top) {
                    IconTileBadge(
                        symbol: tool.fallbackSymbol,
                        primary: tool.target.theme.primaryAccent,
                        secondary: tool.target.theme.secondaryAccent,
                        size: 40
                    )

                    Spacer()

                    if isHovered || isFav {
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                                if isFav {
                                    favoriteIDs.remove(tool.id)
                                } else {
                                    favoriteIDs.insert(tool.id)
                                }
                            }
                            SoundPlayer.play(.toggle)
                        } label: {
                            Image(systemName: isFav ? "star.fill" : "star")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(isFav ? Palette.yellow1 : Color.white.opacity(0.60))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(isFav ? "Saved" : "Save")
                    }
                }

                // Title & 3-Line Description
                VStack(alignment: .leading, spacing: 5) {
                    Text(tool.title.translated)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    Text(tool.description.translated)
                        .font(.system(size: 12))
                        .foregroundColor(Color.white.opacity(0.70))
                        .lineSpacing(1.5)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                // Bottom Row: the Open button
                HStack(alignment: .center) {
                    Spacer()

                    Button {
                        handleToolAction(tool)
                    } label: {
                        Text(tool.actionTitle.translated)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(Color(white: 0.12))
                            .padding(.horizontal, 13)
                            .frame(height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white.opacity(0.94))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 204, maxHeight: 204, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.11 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(isHovered ? 0.24 : 0.14), lineWidth: 1)
            )

            // Top-Left "New" Badge overlapping top border
            if let badge = tool.badge {
                Text(badge.translated)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(tool.target.theme.primaryAccent))
                    .offset(x: -4, y: -7)
            }
        }
        .onHover { hovering in
            hoveredToolID = hovering ? tool.id : (hoveredToolID == tool.id ? nil : hoveredToolID)
        }
    }

    /// What a tool's button does once its sound has played: open the screen the tool belongs to.
    enum ToolAction: Equatable {
        case open(NavigationSection)
    }

    /// The action of `tool`'s button.
    static func action(for tool: ToolCardSpec) -> ToolAction {
        .open(tool.target)
    }

    private func handleToolAction(_ tool: ToolCardSpec) {
        SoundPlayer.play(.toggle)
        switch Self.action(for: tool) {
        case .open(let target):
            onSelectSection(target)
        }
    }
}
