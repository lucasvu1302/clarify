import AppKit
import ClarifyDomain
import SwiftUI

extension AppsScreen {
    // MARK: - Shared Applications Detail Pane

    /// The list of the Uninstaller, Leftovers or Installation Files, with its footer; the Updater draws its own.
    func applicationsDetailPane(for tab: SubModuleTab, horizontalPadding: CGFloat) -> some View {
        let filtered = tab == .uninstaller ? filteredApps : []
        let selectedBytes = selectedTotalBytes
        return VStack(alignment: .leading, spacing: 0) {
            if tab == .installers {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tab.rawValue.translated)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)

                    Text(activeTabDescription(for: tab).translated)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(ManagerSurface.secondaryText)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, 22)
                .padding(.bottom, 6)
            }

            // Quick Selector "Select: All ⌄" Menu row
            HStack(spacing: 6) {
                Text("Select:".translated)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                Menu {
                    Button("All".translated) {
                        switch tab {
                        // All ticks the rows that show; a row the search hides keeps its tick and is never acted on.
                        case .leftovers:
                            AppsListing.selectAll(
                                sortedLeftovers, selected: &selectedLeftoverIDs,
                                deselectedSubcategories: &deselectedSubcategoryIDs)
                        case .installers:
                            selectedInstallerIDs.formUnion(sortedInstallers.map(\.id))
                        case .uninstaller:
                            selectedAppIDs.formUnion(filtered.map(\.id))
                        case .updater, .defaultApps:
                            break
                        }
                    }
                    Button("None".translated) {
                        switch tab {
                        case .leftovers:
                            selectedLeftoverIDs.removeAll()
                            deselectedSubcategoryIDs.removeAll()
                        case .installers:
                            selectedInstallerIDs.removeAll()
                        case .uninstaller:
                            selectedAppIDs.removeAll()
                        case .updater, .defaultApps:
                            break
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(
                            AppsListing.selectLabel(
                                tab: tab, leftovers: leftovers, installers: installers, filtered: filtered,
                                selectedLeftoverIDs: selectedLeftoverIDs, selectedInstallerIDs: selectedInstallerIDs,
                                selectedAppIDs: selectedAppIDs, selectedBytes: selectedBytes
                            ).translated
                        )
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(clarifyMagenta)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(clarifyMagenta)
                    }
                    .contentShape(Rectangle())
                }
                .plainMenuStyle()

                Spacer()

                if tab == .uninstaller {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            expertMode.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: expertMode ? "checkmark.square.fill" : "square")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(expertMode ? clarifyMagenta : ManagerSurface.mutedText)
                            Text("Expert Mode".translated)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(ManagerSurface.secondaryText)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, tab == .installers ? 4 : 14)
            .padding(.bottom, 10)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if tab == .leftovers {
                            // A scan that could not list the apps on the Mac lists no leftover, and says why.
                            if let note = AppsListing.leftoversNote(checked: leftoversChecked) {
                                Label(note, systemImage: "exclamationmark.triangle.fill")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(Palette.hex(0xFBBF24))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(sortedLeftovers) { group in
                                leftoverManagerRow(group, isInstaller: false)
                            }
                        } else if tab == .installers {
                            ForEach(sortedInstallers) { group in
                                leftoverManagerRow(group, isInstaller: true)
                            }
                        } else {
                            ForEach(filtered) { app in
                                appManagerRow(app)
                            }
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, 4)
                    .padding(.bottom, 18)
                }
                .onChange(of: highlightedAppID, initial: true) { _, id in
                    guard let id, tab == .uninstaller else { return }
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                }
            }

            // Dark-frosted bottom footer bar
            ManagerFooter {
                HStack(spacing: 8) {
                    let countText = AppsListing.footerText(
                        tab: tab, leftovers: leftovers, selectedLeftoverIDs: visibleSelectedLeftoverIDs,
                        deselectedSubcategoryIDs: deselectedSubcategoryIDs,
                        selectedInstallerCount: visibleSelectedInstallerIDs.count,
                        selectedAppCount: visibleSelectedAppIDs.count)

                    Text(verbatim: countText)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)

                    Text(verbatim: "|  \(ThemeStyle.formatBytes(selectedBytes))")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(ManagerSurface.secondaryText)
                }
            } action: {
                let actionTitle = tab == .uninstaller ? "Uninstall" : "Remove"
                let hasSelection = AppsListing.canAct(
                    tab: tab, selectedBytes: selectedBytes, leftovers: sortedLeftovers,
                    selectedLeftoverIDs: visibleSelectedLeftoverIDs, deselectedSubcategoryIDs: deselectedSubcategoryIDs)
                ManagerActionButton(
                    title: Text(actionTitle.translated), isEnabled: hasSelection, accent: clarifyMagenta,
                    disabledFill: clarifyDisabledPink, action: performAction)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func vendorFilterRow(_ filter: VendorFilter, count: Int) -> some View {
        let isSelected = vendorFilter == filter
        return Button {
            vendorFilter = filter
        } label: {
            HStack {
                Text(filter.rawValue.translated)
                    .font(.system(size: 12.5, weight: isSelected ? .bold : .regular))
                    .foregroundColor(ManagerSurface.primaryText)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 11.5))
                    .foregroundColor(ManagerSurface.mutedText)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? ManagerSurface.selectedRow : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The formatter the dates use, with the region and time zone it was made in; it is made again only when either
    /// changed since, as File Review's is.
    static var rowDateFormatter: (locale: Locale, timeZone: TimeZone, formatter: DateFormatter)?

    /// A date as the screen shows it, such as "Oct 12, 2026": the catalog's date pattern, in the region and time zone
    /// macOS uses now unless others are given.
    static func rowDateText(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        if let made = rowDateFormatter, made.locale == locale, made.timeZone == timeZone {
            return made.formatter.string(from: date)
        }
        let df = DateFormatter()
        df.locale = locale
        df.timeZone = timeZone
        df.dateFormat = String(localized: "MMM d, yyyy", comment: "Date pattern")
        rowDateFormatter = (locale, timeZone, df)
        return df.string(from: date)
    }

    func appManagerRow(_ app: InstalledAppInfo) -> some View {
        let isChecked = selectedAppIDs.contains(app.id)
        let isExpanded = expandedAppIDs.contains(app.id)
        let appTitle = app.displayName.hasSuffix(".app") ? app.displayName : "\(app.displayName).app"

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    if isChecked { selectedAppIDs.remove(app.id) } else { selectedAppIDs.insert(app.id) }
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(clarifyMagenta.opacity(0.75), lineWidth: 1.3)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(isChecked ? clarifyMagenta : Color.clear)
                            )
                            .frame(width: 16, height: 16)
                        if isChecked {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Image(nsImage: icons.icon(forFile: app.bundleURL.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(appTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(ManagerSurface.primaryText)
                        .lineLimit(1)

                    if let note = removalNotes[app.id] {
                        Text(verbatim: note)
                            .font(.system(size: 11.5))
                            .foregroundColor(ManagerSurface.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let place = removalLocations[app.id] {
                        StagedPlaceButton(place: place, accent: clarifyMagenta)
                    }
                }

                Spacer()

                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(clarifyMagenta)
                    .frame(width: 20, height: 20)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(clarifyMagenta.opacity(0.18))
                    )

                // When Spotlight says the app was last opened; blank when it has no date.
                Text(verbatim: app.lastUsedDate.map { Self.rowDateText($0) } ?? "")
                    .font(.system(size: 12))
                    .foregroundColor(ManagerSurface.mutedText)
                    .frame(width: 86, alignment: .trailing)

                Text(ThemeStyle.formatBytes(app.totalSizeBytes))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .frame(width: 64, alignment: .trailing)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isExpanded { expandedAppIDs.remove(app.id) } else { expandedAppIDs.insert(app.id) }
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(clarifyMagenta)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 4)
            .background(
                // The app a link, Open With or a drop pointed at, marked but not ticked.
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(highlightedAppID == app.id ? clarifyMagenta.opacity(0.16) : Color.clear)
                    .padding(.horizontal, -6)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.16)) {
                    if isExpanded { expandedAppIDs.remove(app.id) } else { expandedAppIDs.insert(app.id) }
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    if AppsListing.canReset(app, ignoreList: currentIgnoreList) {
                        HStack(spacing: 8) {
                            Spacer()
                            Button {
                                requestResetApplication(app)
                            } label: {
                                Label("Reset App…".translated, systemImage: "arrow.counterclockwise")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(clarifyMagenta)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(clarifyMagenta.opacity(0.18))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.trailing, 6)
                        .padding(.bottom, 4)
                    }

                    if expertMode {
                        // A file's tick takes effect with its app's: while the app is not ticked, its rows are dimmed.
                        ForEach(AppsListing.expertServiceFiles(of: app)) { serviceFile in
                            expertServiceFileSection(app: app, file: serviceFile)
                        }
                        .opacity(isChecked ? 1 : 0.55)
                    } else {
                        let resolved = AppsListing.resolvedUninstallApp(
                            app, expertMode: false, expertSelections: expertSelections,
                            loadedFolderItems: loadedFolderItems)
                        ForEach(AppsListing.subrows(of: app), id: \.title) { row in
                            appSubCategoryRow(
                                title: row.title, file: row.file, size: row.size,
                                state: isChecked
                                    ? AppsListing.subrowState(row, app: app, resolved: resolved) : .off)
                        }
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 6)
            }
        }
    }

    func expertServiceFileSection(app: InstalledAppInfo, file: ServiceFile) -> some View {
        let selection = AppsListing.expertSelection(
            for: app, selections: expertSelections, loaded: loadedFolderItems)
        let state = selection.state(file.url)
        let isFolderExpanded = folderLoader.isExpanded(file.url)
        let canExpandFolder = file.opensInExpertMode

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Rectangle()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 1.5)
                    .padding(.leading, 24)
                    .padding(.trailing, 18)

                Button {
                    // A file's tick never ticks its app: Uninstall takes only apps the user ticked.
                    var updated = selection
                    updated.set(file.url, state != .on)
                    expertSelections[app.id] = updated
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .strokeBorder(clarifyMagenta.opacity(0.75), lineWidth: 1.2)
                            .background(
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(state == .off ? Color.clear : clarifyMagenta)
                            )
                            .frame(width: 15, height: 15)
                        if state == .on {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                        } else if state == .mixed {
                            Image(systemName: "minus")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 10)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(file.kind.title.translated)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(ManagerSurface.primaryText)
                        if file.isShared {
                            Text("Shared".translated)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Palette.hex(0xFCD34D))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Palette.hex(0xF59E0B).opacity(0.20)))
                        }
                    }
                    Text(verbatim: file.url.lastPathComponent)
                        .font(.system(size: 11))
                        .foregroundColor(ManagerSurface.mutedText)
                        .lineLimit(1)
                }

                Spacer()

                Text(ThemeStyle.formatBytes(file.size))
                    .font(.system(size: 11.5))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .padding(.trailing, 6)

                if canExpandFolder {
                    Button {
                        toggleExpertFolder(file.url)
                    } label: {
                        Image(systemName: isFolderExpanded ? "chevron.down" : "folder.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(clarifyMagenta)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([file.url])
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(clarifyMagenta)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 4)

            if isFolderExpanded, let children = loadedFolderItems[file.url] {
                ForEach(children) { child in
                    let childState = selection.state(child.url)
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(Color.white.opacity(0.16))
                            .frame(width: 1.5)
                            .padding(.leading, 44)
                            .padding(.trailing, 16)

                        Button {
                            var updated = selection
                            updated.set(child.url, childState != .on)
                            expertSelections[app.id] = updated
                        } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .strokeBorder(clarifyMagenta.opacity(0.75), lineWidth: 1.2)
                                    .background(
                                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                            .fill(childState == .off ? Color.clear : clarifyMagenta)
                                    )
                                    .frame(width: 14, height: 14)
                                if childState == .on {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundColor(.white)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 10)

                        Text(verbatim: child.url.lastPathComponent)
                            .font(.system(size: 12))
                            .foregroundColor(ManagerSurface.primaryText)
                            .lineLimit(1)

                        Spacer()

                        Text(ThemeStyle.formatBytes(child.size))
                            .font(.system(size: 11))
                            .foregroundColor(ManagerSurface.mutedText)
                            .padding(.trailing, 30)
                    }
                    .frame(height: 26)
                }
            }
        }
    }

    func resetConfirmationOverlay(for app: InstalledAppInfo) -> some View {
        let targets = AppsListing.resetURLs(
            for: app, selections: expertSelections, loaded: loadedFolderItems, keepPreferences: keepPreferencesOnReset)
        let totalBytes = AppsListing.sizes(of: targets, app: app, loaded: loadedFolderItems).reduce(0, +)
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path + "/"
        let asksForAdministrator = targets.contains { !$0.standardizedFileURL.path.hasPrefix(homePath) }

        return ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(nsImage: icons.icon(forFile: app.bundleURL.path))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "Reset \(app.displayName)?"))
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(ManagerSurface.primaryText)
                        Text(
                            "Moves the app's data to the Trash: its caches, preferences, saved state, logs and support files. The app, its background services and what its installer put in place stay."
                                .translated
                        )
                        .font(.system(size: 12.5))
                        .foregroundColor(ManagerSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: $keepPreferencesOnReset) {
                        Text("Keep application preferences (.plist)".translated)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(ManagerSurface.primaryText)
                    }
                    .toggleStyle(.checkbox)
                    Text("With preferences kept, a sandboxed app keeps its whole container.".translated)
                        .font(.system(size: 11.5))
                        .foregroundColor(ManagerSurface.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Each item the Reset moves, by name, as Uninstall's own files are listed.
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(targets, id: \.self) { url in
                            Text(verbatim: url.lastPathComponent)
                                .font(.system(size: 11.5))
                                .foregroundColor(ManagerSurface.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)

                HStack {
                    Text(verbatim: "\(ThemeStyle.itemCount(targets.count)) · \(ThemeStyle.formatBytes(totalBytes))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(ManagerSurface.secondaryText)
                    Spacer()
                }
                if asksForAdministrator {
                    Text("Items shared by all users of this Mac may ask for an administrator's password.".translated)
                        .font(.system(size: 11.5))
                        .foregroundColor(ManagerSurface.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    Spacer()
                    Button {
                        resetTargetApp = nil
                        followPendingDeepLink()
                    } label: {
                        Text("Cancel".translated)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(ManagerSurface.secondaryText)
                            .padding(.horizontal, 14)
                            .frame(height: 32)
                    }
                    .buttonStyle(.plain)

                    Button {
                        confirmResetApplication(app, keepPreferences: keepPreferencesOnReset)
                    } label: {
                        Text("Move Data to Trash".translated)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(targets.isEmpty ? clarifyDisabledPink : clarifyMagenta)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(targets.isEmpty)
                }
            }
            .padding(22)
            .frame(width: 460)
            .darkFrostedManagerSheet(cornerRadius: 14)
        }
    }

    func appSubCategoryRow(
        title: String,
        file: URL,
        size: Int64?,
        state: NestedSelection.State
    ) -> some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color.white.opacity(0.16))
                .frame(width: 1.5)
                .padding(.leading, 24)
                .padding(.trailing, 22)

            ZStack {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .strokeBorder(clarifyMagenta.opacity(0.75), lineWidth: 1.2)
                    .background(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(state == .off ? Color.clear : clarifyMagenta)
                    )
                    .frame(width: 15, height: 15)
                if state == .on {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                } else if state == .mixed {
                    Image(systemName: "minus")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                }
            }
            .padding(.trailing, 14)

            Text(title.translated)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(ManagerSurface.primaryText)

            Spacer()

            if let size {
                Text(ThemeStyle.formatBytes(size))
                    .font(.system(size: 11.5))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .padding(.trailing, 10)
            }

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([file])
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(clarifyMagenta)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 32)
    }

    func leftoverManagerRow(_ group: LeftoverGroup, isInstaller: Bool) -> some View {
        let isChecked = isInstaller ? selectedInstallerIDs.contains(group.id) : selectedLeftoverIDs.contains(group.id)
        let isExpanded = expandedLeftoverIDs.contains(group.id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    if isInstaller {
                        if isChecked {
                            selectedInstallerIDs.remove(group.id)
                        } else {
                            selectedInstallerIDs.insert(group.id)
                        }
                    } else {
                        if isChecked {
                            selectedLeftoverIDs.remove(group.id)
                        } else {
                            selectedLeftoverIDs.insert(group.id)
                        }
                    }
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(clarifyMagenta.opacity(0.75), lineWidth: 1.3)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(isChecked ? clarifyMagenta : Color.clear)
                            )
                            .frame(width: 16, height: 16)
                        if isChecked {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isInstaller {
                    AppsInstallersIconView(size: 32)
                } else {
                    IconTileBadge(
                        symbol: group.displayName.hasSuffix(".plist")
                            ? "doc.plaintext.fill" : "puzzlepiece.extension.fill",
                        primary: ModuleTheme.apps.primaryAccent,
                        secondary: ModuleTheme.apps.secondaryAccent,
                        size: 32
                    )
                }

                // The group's name, with why the last removal left a file of it when it did
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.displayName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(ManagerSurface.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let note = removalNotes[group.id] {
                        Text(verbatim: note)
                            .font(.system(size: 11.5))
                            .foregroundColor(ManagerSurface.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let place = removalLocations[group.id] {
                        StagedPlaceButton(place: place, accent: clarifyMagenta)
                    }
                }

                Spacer()

                if !isInstaller {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(clarifyMagenta)
                        .frame(width: 20, height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(clarifyMagenta.opacity(0.18))
                        )
                }

                Text(ThemeStyle.formatBytes(group.totalSizeBytes))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .frame(width: 62, alignment: .trailing)

                if !isInstaller {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            if isExpanded {
                                expandedLeftoverIDs.remove(group.id)
                            } else {
                                expandedLeftoverIDs.insert(group.id)
                            }
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(clarifyMagenta)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .onTapGesture {
                if !isInstaller {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isExpanded {
                            expandedLeftoverIDs.remove(group.id)
                        } else {
                            expandedLeftoverIDs.insert(group.id)
                        }
                    }
                }
            }

            if isExpanded && !isInstaller {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(group.subcategories) { subcat in
                        let isSubChecked = isChecked && !deselectedSubcategoryIDs.contains(subcat.id)
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(Color.white.opacity(0.16))
                                .frame(width: 1.5)
                                .padding(.leading, 24)
                                .padding(.trailing, 22)

                            Button {
                                if isSubChecked {
                                    deselectedSubcategoryIDs.insert(subcat.id)
                                } else {
                                    deselectedSubcategoryIDs.remove(subcat.id)
                                    selectedLeftoverIDs.insert(group.id)
                                }
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                        .strokeBorder(clarifyMagenta.opacity(0.75), lineWidth: 1.2)
                                        .background(
                                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                                .fill(isSubChecked ? clarifyMagenta : Color.clear)
                                        )
                                        .frame(width: 15, height: 15)
                                    if isSubChecked {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundColor(.white)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 14)

                            Text(subcat.title.translated)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(ManagerSurface.primaryText)

                            Spacer()

                            Button {
                                if let first = subcat.files.first {
                                    NSWorkspace.shared.activateFileViewerSelecting([first])
                                }
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(clarifyMagenta)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(height: 32)
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 6)
            }
        }
    }
}
