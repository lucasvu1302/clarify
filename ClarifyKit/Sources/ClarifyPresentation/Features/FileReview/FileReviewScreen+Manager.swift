import AppKit
import ClarifyDomain
import SwiftUI

extension FileReviewScreen {
    // MARK: - Stage 4: Dark-Frosted "File Review Manager"

    func openManager(mode: ManagerMode) {
        switch mode {
        case .allFiles, .largeUnopenedFocused:
            activeCategory = .largeUnopened
            activeLargeSubFilter = .allFiles
            sortOrder = .size
        case .duplicatesFocused:
            activeCategory = .duplicates
            selectedDuplicateGroupID = scanResult.duplicateGroups.first?.id
            sortOrder = .size
        case .lookalikePhotosFocused:
            activeCategory = .lookalikePhotos
            selectedSimilarGroupID = scanResult.lookalikePhotoGroups.first?.id
            sortOrder = .size
        case .downloadsFocused:
            activeCategory = .downloads
            activeLargeSubFilter = .allFiles
            sortOrder = .date
        }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            stage = .manager(mode)
        }
    }

    func fileReviewManagerSheet(mode: ManagerMode) -> some View {
        VStack(spacing: 0) {
            // 1. Top Navigation Header Bar of Dark-Frosted Manager
            managerTopBar
                .frame(height: 46)

            Divider().background(ManagerSurface.divider)

            // 2. Main Body: Distinct Layout Depending on Which Card Button Was Clicked!
            Group {
                switch mode {
                case .duplicatesFocused:
                    // 2-Column Duplicates View
                    HStack(spacing: 0) {
                        duplicatesGroupsColumn
                            .frame(width: 248)
                        Divider().background(ManagerSurface.divider)
                        duplicatesCopiesRightColumn
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                case .lookalikePhotosFocused:
                    // 2-Column Look-alike Photos View
                    HStack(spacing: 0) {
                        lookalikePhotosGroupsColumn
                            .frame(width: 248)
                        Divider().background(ManagerSurface.divider)
                        lookalikePhotosComparisonRightColumn
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                case .downloadsFocused:
                    // 2-Column Google Chrome Downloads View
                    HStack(spacing: 0) {
                        downloadsSubFilterColumn
                            .frame(width: 224)
                        Divider().background(ManagerSurface.divider)
                        downloadsRightColumn
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                case .allFiles, .largeUnopenedFocused:
                    // 3-Column Full Manager View
                    HStack(spacing: 0) {
                        leftmostCategorySidebar
                            .frame(width: 176)
                        Divider().background(ManagerSurface.divider)

                        // Middle Column switches by activeCategory
                        switch activeCategory {
                        case .largeUnopened:
                            largeUnopenedSubFilterColumn
                                .frame(width: 204)
                            Divider().background(ManagerSurface.divider)
                            largeUnopenedRightColumn
                                .frame(maxWidth: .infinity, maxHeight: .infinity)

                        case .duplicates:
                            duplicatesGroupsColumn
                                .frame(width: 236)
                            Divider().background(ManagerSurface.divider)
                            duplicatesCopiesRightColumn
                                .frame(maxWidth: .infinity, maxHeight: .infinity)

                        case .lookalikePhotos:
                            lookalikePhotosGroupsColumn
                                .frame(width: 236)
                            Divider().background(ManagerSurface.divider)
                            lookalikePhotosComparisonRightColumn
                                .frame(maxWidth: .infinity, maxHeight: .infinity)

                        case .downloads:
                            downloadsSubFilterColumn
                                .frame(width: 204)
                            Divider().background(ManagerSurface.divider)
                            downloadsRightColumn
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 3. Dark-Frosted Bottom Action Footer Bar
            managerBottomBar
        }
        .darkFrostedManagerSheet(cornerRadius: 14)
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    // MARK: - Manager Top Header Bar ("< Back", "File Review Manager", "🔍", "Sort by: Size ⌄")

    var managerTopBar: some View {
        ZStack {
            HStack(spacing: 14) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        stage = .bentoSummary
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(Self.managerPink)
                        Text("Back")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(ManagerSurface.primaryText)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                if showingSearchField {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Self.managerPink)
                        TextField("Search files...", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundColor(.white)
                            .frame(width: 140)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundColor(ManagerSurface.secondaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.white.opacity(0.09))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                    )
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showingSearchField.toggle()
                        if !showingSearchField { searchText = "" }
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Self.managerPink)
                }
                .buttonStyle(.plain)

                HStack(spacing: 4) {
                    Text("Sort by:")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(ManagerSurface.primaryText)

                    Menu {
                        ForEach(SortOrder.allCases, id: \.self) { order in
                            Button(order.rawValue.translated) {
                                sortOrder = order
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(sortOrder.rawValue.translated)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(Self.managerPink)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(Self.managerPink)
                        }
                        .contentShape(Rectangle())
                    }
                    .plainMenuStyle()
                }
            }
            .padding(.horizontal, 18)

            Text("File Review Manager")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(ManagerSurface.primaryText)
        }
    }

    // MARK: - Column 1 (3-Column Mode): Leftmost Category Sidebar

    var leftmostCategorySidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(FileReviewCategoryKind.allCases) { category in
                let isSelected = activeCategory == category
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        activeCategory = category
                        if category == .duplicates && selectedDuplicateGroupID == nil {
                            selectedDuplicateGroupID = scanResult.duplicateGroups.first?.id
                        }
                        if category == .lookalikePhotos && selectedSimilarGroupID == nil {
                            selectedSimilarGroupID = scanResult.lookalikePhotoGroups.first?.id
                        }
                    }
                } label: {
                    HStack {
                        Text(category.rawValue.translated)
                            .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                            .foregroundColor(isSelected ? ManagerSurface.primaryText : ManagerSurface.secondaryText)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? managerLavender : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .background(ManagerSurface.sidebarFill)
    }

    // MARK: - Column 2A: "Large Unopened Files" Sub-Filter Column

    var largeUnopenedSubFilterColumn: some View {
        let items = scanResult.largeUnopenedItems
        let allBytes = model.largeUnopenedBytes
        let selBytes = items.filter { selectedItemIDs.contains($0.id) }.reduce(Int64(0)) { $0 + $1.sizeBytes }

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Large Unopened Files")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)
                    .padding(.horizontal, 10)

                Text(
                    "These are your own files, large and long unopened. Check each one before you remove it."
                )
                .font(.system(size: 11.5, weight: .regular))
                .foregroundColor(ManagerSurface.secondaryText)
                .lineSpacing(1.5)
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 10)

                subFilterRow(
                    title: "All Files",
                    sizeText: ThemeStyle.formatBytes(allBytes),
                    isSelected: activeLargeSubFilter == .allFiles
                ) {
                    activeLargeSubFilter = .allFiles
                }

                subFilterRow(
                    title: "Selected",
                    sizeText: selBytes == 0 ? "0 KB" : ThemeStyle.formatBytes(selBytes),
                    isSelected: activeLargeSubFilter == .selected
                ) {
                    activeLargeSubFilter = .selected
                }

                Text("By Kind")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.top, 12)
                    .padding(.bottom, 2)

                ForEach(FileReviewKindFilter.allCases) { k in
                    let kBytes = model.largeUnopenedBytes(kind: k)
                    subFilterRow(
                        title: k.rawValue,
                        sizeText: ThemeStyle.formatBytes(kBytes),
                        isSelected: activeLargeSubFilter == .kind(k)
                    ) {
                        activeLargeSubFilter = .kind(k)
                    }
                }

                Text("By Size")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.top, 12)
                    .padding(.bottom, 2)

                ForEach(FileReviewSizeFilter.allCases) { s in
                    let sBytes = model.largeUnopenedBytes(size: s)
                    subFilterRow(
                        title: s.rawValue,
                        sizeText: ThemeStyle.formatBytes(sBytes),
                        isSelected: activeLargeSubFilter == .size(s)
                    ) {
                        activeLargeSubFilter = .size(s)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 16)
        }
    }

    // MARK: - Column 2B: "Duplicates found" Groups Column

    var duplicatesGroupsColumn: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Duplicates found")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)
                    .padding(.horizontal, 10)

                Text(
                    "Files with exactly the same content, in groups. Keep one copy of each; the copies you tick go to the Trash."
                )
                .font(.system(size: 11.5, weight: .regular))
                .foregroundColor(ManagerSurface.secondaryText)
                .lineSpacing(1.5)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)

                let shownGroups = Self.duplicateGroups(scanResult.duplicateGroups, matching: searchText)
                ForEach(shownGroups) { group in
                    let isSelected =
                        Self.shownGroupID(selectedDuplicateGroupID, among: shownGroups.map(\.id)) == group.id

                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            selectedDuplicateGroupID = group.id
                        }
                    } label: {
                        HStack(spacing: 10) {
                            FileReviewItemIconView(
                                iconType: group.iconType,
                                fileURL: group.copies.first?.url,
                                size: 32,
                                images: images
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.title)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(ManagerSurface.primaryText)
                                    .lineLimit(1)

                                Text(ThemeStyle.formatBytes(group.totalSizeBytes))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(ManagerSurface.secondaryText)
                            }

                            Spacer(minLength: 4)

                            Text("\(group.badgeCount)")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                                .padding(.horizontal, 6)
                                .frame(height: 19)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(isSelected ? Color.white.opacity(0.20) : Color.white.opacity(0.10))
                                )
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSelected ? managerLavender : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 16)
        }
    }

    // MARK: - Right Column for Duplicates

    var duplicatesCopiesRightColumn: some View {
        let shownGroups = Self.duplicateGroups(scanResult.duplicateGroups, matching: searchText)
        let activeID = Self.shownGroupID(selectedDuplicateGroupID, among: shownGroups.map(\.id))
        let activeGroup = shownGroups.first { $0.id == activeID }

        return VStack(alignment: .leading, spacing: 0) {
            // Top "Select: None ⌄" Header Row
            HStack(spacing: 4) {
                Text("Select:")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                Menu {
                    Button("Auto-Select Duplicate Copies") {
                        if let g = activeGroup {
                            selectedItemIDs = Self.autoSelected(g.copies.map(\.id), in: selectedItemIDs)
                        }
                    }
                    Button("Select All in Group") {
                        if let g = activeGroup {
                            for copy in g.copies { selectedItemIDs.insert(copy.id) }
                        }
                    }
                    Button("Select None") {
                        if let g = activeGroup {
                            for copy in g.copies { selectedItemIDs.remove(copy.id) }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        let selInGroup = activeGroup?.copies.filter { selectedItemIDs.contains($0.id) }.count ?? 0
                        Text(selInGroup == 0 ? "None" : "\(selInGroup) Selected")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Self.managerPink)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Self.managerPink)
                    }
                    .contentShape(Rectangle())
                }
                .plainMenuStyle()

                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 10)

            if let group = activeGroup {
                fileTableRightColumn(items: group.copies)
            } else {
                Spacer()
            }
        }
    }

    // MARK: - Column 2C: "Similars found" Groups + Right Photo List Column

    var lookalikePhotosGroupsColumn: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Similars found")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)
                    .padding(.horizontal, 10)

                Text(
                    "Photos that look almost the same, in groups. Keep the shots you like; the ones you tick go to the Trash."
                )
                .font(.system(size: 11.5, weight: .regular))
                .foregroundColor(ManagerSurface.secondaryText)
                .lineSpacing(1.5)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)

                let shownGroups = Self.similarGroups(scanResult.lookalikePhotoGroups, matching: searchText)
                ForEach(shownGroups) { group in
                    let isSelected = Self.shownGroupID(selectedSimilarGroupID, among: shownGroups.map(\.id)) == group.id

                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            selectedSimilarGroupID = group.id
                        }
                    } label: {
                        HStack(spacing: 10) {
                            FileReviewItemIconView(
                                iconType: .image,
                                fileURL: group.photos.first?.url,
                                size: 34,
                                images: images
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: group.title)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(ManagerSurface.primaryText)
                                    .lineLimit(1)

                                Text(ThemeStyle.formatBytes(group.totalSizeBytes))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(ManagerSurface.secondaryText)
                            }

                            Spacer(minLength: 4)

                            Text("\(group.photos.count)")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                                .padding(.horizontal, 6)
                                .frame(height: 19)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(isSelected ? Color.white.opacity(0.20) : Color.white.opacity(0.10))
                                )
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSelected ? managerLavender : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 16)
        }
    }

    var lookalikePhotosComparisonRightColumn: some View {
        let shownGroups = Self.similarGroups(scanResult.lookalikePhotoGroups, matching: searchText)
        let activeID = Self.shownGroupID(selectedSimilarGroupID, among: shownGroups.map(\.id))
        let activeGroup = shownGroups.first { $0.id == activeID }
        let shownPhotos =
            activeGroup.map { Self.shownPhotos(of: $0, searchText: searchText, sortOrder: sortOrder) } ?? []

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("Select:")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                Menu {
                    Button("Keep Best & Select Rest") {
                        selectedItemIDs = Self.autoSelected(shownPhotos.map(\.id), in: selectedItemIDs)
                    }
                    Button("Select All in Group") {
                        for photo in shownPhotos { selectedItemIDs.insert(photo.id) }
                    }
                    Button("Select None") {
                        if let g = activeGroup {
                            for photo in g.photos { selectedItemIDs.remove(photo.id) }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        let selInGroup = shownPhotos.filter { selectedItemIDs.contains($0.id) }.count
                        Text(selInGroup == 0 ? "None" : "\(selInGroup) Selected")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Self.managerPink)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Self.managerPink)
                    }
                    .contentShape(Rectangle())
                }
                .plainMenuStyle()

                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 10)

            if let group = activeGroup {
                fileTableRightColumn(items: applySearchAndSort(to: group.photos))
            } else {
                Spacer()
            }
        }
    }

    var largeUnopenedRightColumn: some View {
        let items = filteredItemsForLargeUnopened

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("Select:")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                Menu {
                    Button("Select All") {
                        for item in items { selectedItemIDs.insert(item.id) }
                    }
                    Button("Select None") {
                        for item in items { selectedItemIDs.remove(item.id) }
                    }
                } label: {
                    HStack(spacing: 3) {
                        let selCount = items.filter { selectedItemIDs.contains($0.id) }.count
                        Text(selCount == 0 ? "None" : "\(selCount) Selected")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Self.managerPink)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Self.managerPink)
                    }
                    .contentShape(Rectangle())
                }
                .plainMenuStyle()

                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 10)

            fileTableRightColumn(items: items)
        }
    }

    // MARK: - Column 2D: "Downloads" Sub-Filter Column + Right Profile Grouped Column

    var downloadsSubFilterColumn: some View {
        let allBytes = model.downloadsBytes
        let fromChrome = Self.downloadsComeFromChrome(scanResult.downloadItems)

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Downloads")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)
                    .padding(.horizontal, 10)

                Text(
                    "The files in your Downloads folder, from installers to archives. The ones you tick go to the Trash."
                )
                .font(.system(size: 11.5, weight: .regular))
                .foregroundColor(ManagerSurface.secondaryText)
                .lineSpacing(1.5)
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 10)

                // Where the downloads came from: one row, which does nothing when clicked, so it is not a button.
                HStack(spacing: 10) {
                    if fromChrome {
                        FileReviewChromeIconView(size: 30)
                    } else {
                        FileReviewDownloadsFolderIconView(size: 30)
                    }

                    (fromChrome ? Text("Google Chrome") : Text("Downloads folder"))
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(ThemeStyle.formatBytes(allBytes))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(ManagerSurface.secondaryText)
                }
                .padding(.horizontal, 10)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(managerLavender)
                )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 16)
        }
    }

    var downloadsRightColumn: some View {
        let items = filteredItemsForDownloads
        let groupedByProfile = Self.profileSections(of: items)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("Select:")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                Menu {
                    Button("Select All") {
                        for item in items { selectedItemIDs.insert(item.id) }
                    }
                    Button("Select None") {
                        for item in items { selectedItemIDs.remove(item.id) }
                    }
                } label: {
                    HStack(spacing: 3) {
                        let selCount = items.filter { selectedItemIDs.contains($0.id) }.count
                        Text(selCount == 0 ? "None" : "\(selCount) Selected")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Self.managerPink)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Self.managerPink)
                    }
                    .contentShape(Rectangle())
                }
                .plainMenuStyle()

                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(groupedByProfile.enumerated()), id: \.element.profile) { idx, section in
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(ManagerSurface.secondaryText)

                            Circle()
                                .fill(
                                    idx == 0
                                        ? Color(red: 0.12, green: 0.48, blue: 0.90)
                                        : Color(red: 0.38, green: 0.20, blue: 0.78)
                                )
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white)
                                )

                            Text(section.profile)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)

                            Text(verbatim: ThemeStyle.itemCount(section.items.count))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(ManagerSurface.secondaryText)
                                .padding(.horizontal, 7)
                                .frame(height: 19)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color.white.opacity(0.10))
                                )

                            Spacer()

                            Text(ThemeStyle.formatBytes(section.totalBytes))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, idx == 0 ? 4 : 10)
                        .padding(.bottom, 2)

                        ForEach(section.items) { item in
                            fileRow(item)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
    }

    func subFilterRow(
        title: String,
        sizeText: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Text(title.translated)
                    .font(.system(size: 12.5, weight: isSelected ? .bold : .medium))
                    .foregroundColor(isSelected ? ManagerSurface.primaryText : ManagerSurface.secondaryText)
                Spacer()
                Text(sizeText)
                    .font(.system(size: 12, weight: isSelected ? .bold : .regular))
                    .foregroundColor(isSelected ? ManagerSurface.primaryText : ManagerSurface.mutedText)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? managerLavender : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }
}
