import ClarifyDomain
import SwiftUI

// MARK: - Dark-Frosted Stage-4 Manager Surface Tokens (ADR-CLARIFY-2026-11-26-002)

enum ManagerSurface {
    static let panelFill = Color(red: 0.05, green: 0.07, blue: 0.12).opacity(0.82)
    static let panelStroke = Color.white.opacity(0.13)
    static let sidebarFill = Color.white.opacity(0.03)
    static let footerFill = Color.white.opacity(0.055)
    static let divider = Color.white.opacity(0.10)
    static let selectedRow = Color.white.opacity(0.12)
    static let hoverRow = Color.white.opacity(0.07)
    static let primaryText = Color.white.opacity(0.94)
    static let secondaryText = Color.white.opacity(0.64)
    static let mutedText = Color.white.opacity(0.46)
    static let disabledActionFill = Color.white.opacity(0.14)
}

extension View {
    func darkFrostedManagerSheet(cornerRadius: CGFloat = 13) -> some View {
        self
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(ManagerSurface.panelStroke, lineWidth: 1)
            )
            // The panel's shape casts the one shadow; on the whole view it would shadow every label and row (UF14).
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(ManagerSurface.panelFill)
                    .shadow(color: Color.black.opacity(0.32), radius: 16, x: 0, y: 8)
            )
    }
}

/// The top bar of a module's manager: Back on the left, the manager's name in the middle, and the search button and
/// the sort menu on the right, with the search field before them while it shows.
struct ManagerTopBar<SortItems: View>: View {
    enum SortTitle {
        case inMenu
        case beforeMenu(valueSpacing: CGFloat)
    }

    let title: LocalizedStringKey
    let accent: Color
    var spacing: CGFloat = 14
    var sortTitle = SortTitle.inMenu
    @Binding var showingSearch: Bool
    /// The search field's text; nil for a manager without search, which shows no search button.
    let searchText: Binding<String>?
    let sortOrder: String
    let onBack: () -> Void
    @ViewBuilder let sortItems: () -> SortItems

    var body: some View {
        ZStack {
            HStack(spacing: spacing) {
                Button(action: onBack) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(accent)
                        Text("Back")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(ManagerSurface.primaryText)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.09))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                if showingSearch, let searchText {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundColor(accent)
                        TextField("Search", text: searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundColor(.white)
                            .frame(width: 150)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.09)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                    )
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        let next = ManagerSearch.toggled(showing: showingSearch, text: searchText?.wrappedValue ?? "")
                        showingSearch = next.showing
                        searchText?.wrappedValue = next.text
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(accent)
                        .padding(6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                switch sortTitle {
                case .inMenu:
                    Menu {
                        sortItems()
                    } label: {
                        HStack(spacing: 4) {
                            Text("Sort by:")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                            Text(sortOrder.translated)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(accent)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .plainMenuStyle()
                case .beforeMenu(let valueSpacing):
                    HStack(spacing: 4) {
                        Text("Sort by:")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(ManagerSurface.primaryText)

                        Menu {
                            sortItems()
                        } label: {
                            HStack(spacing: valueSpacing) {
                                Text(sortOrder.translated)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(accent)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundColor(accent)
                            }
                            .contentShape(Rectangle())
                        }
                        .plainMenuStyle()
                    }
                }
            }

            Text(title)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(ManagerSurface.primaryText)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }
}

extension View {
    /// A menu that draws its whole label as plain text in the label's own style: `.menuStyle(.borderlessButton)`
    /// draws only the label's first part, so a "Sort by: Items Count" label would lose its value (R10).
    func plainMenuStyle() -> some View {
        menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
    }
}

/// The word a manager's Select menu shows for what is ticked: None when nothing is, All when everything listed is,
/// and the count in between, never "All" for part of the list (R11).
enum SelectionSummary: Equatable {
    case none
    case all
    case some(Int)

    init(selected: Int, of total: Int) {
        if selected <= 0 {
            self = .none
        } else if selected >= total {
            self = .all
        } else {
            self = .some(selected)
        }
    }

    var text: Text {
        switch self {
        case .none: Text("None")
        case .all: Text("All")
        case .some(let count): Text("\(count) Selected")
        }
    }
}

/// The footer of a module's manager: dark frosted bar 60 points high over the active page's ambient color space.
struct ManagerFooter<Summary: View, Action: View>: View {
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let action: () -> Action

    var body: some View {
        ZStack {
            summary()

            HStack {
                Spacer()

                action()
            }
            .padding(.horizontal, 20)
        }
        .frame(height: 60)
        .background(ManagerSurface.footerFill)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(ManagerSurface.divider)
                .frame(height: 1)
        }
    }
}

/// A manager's primary action button: it acts only while `isEnabled`, which the manager sets from what is ticked, and
/// is dimmed and does nothing otherwise; white text on its fill reads at 4.5:1 whatever the accent (UF11).
struct ManagerActionButton: View {
    let title: Text
    let isEnabled: Bool
    let accent: Color
    let disabledFill: Color
    let action: () -> Void

    init(title: Text, isEnabled: Bool, accent: Color, disabledFill: Color, action: @escaping () -> Void) {
        self.title = title
        self.isEnabled = isEnabled
        self.accent = accent
        self.disabledFill = disabledFill
        self.action = action
    }

    init(title: LocalizedStringKey, isEnabled: Bool, accent: Color, disabledFill: Color, action: @escaping () -> Void) {
        self.init(title: Text(title), isEnabled: isEnabled, accent: accent, disabledFill: disabledFill, action: action)
    }

    var body: some View {
        Button(action: action) {
            title
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(isEnabled ? .white : Color.white.opacity(0.45))
                .padding(.horizontal, 18)
                .frame(height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isEnabled ? Palette.legibleFill(behindWhiteText: accent) : disabledFill)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// A 17-point square checkbox with rounded corners: filled with the accent and checked, or outlined in it.
struct SquareCheckbox: View {
    @Binding var isChecked: Bool
    let accent: Color

    var body: some View {
        Button {
            isChecked.toggle()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(isChecked ? accent : accent.opacity(0.78), lineWidth: 1.4)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isChecked ? accent : Color.clear)
                    )
                    .frame(width: 17, height: 17)

                if isChecked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// What the managers' magnifier does to their search field.
enum ManagerSearch {
    /// The field after a press of the magnifier: shown, or hidden with its text cleared, so a hidden field never keeps
    /// filtering the rows or what Select All, the counts and the actions take (T11 review).
    static func toggled(showing: Bool, text: String) -> (showing: Bool, text: String) {
        showing ? (false, "") : (true, text)
    }
}
