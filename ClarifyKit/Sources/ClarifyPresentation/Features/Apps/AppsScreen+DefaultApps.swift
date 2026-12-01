import AppKit
import ClarifyDomain
import SwiftUI

extension AppsScreen {
    // MARK: - Default Apps Master-Detail Body (5 Document & URL Scheme Roles)

    var defaultAppsMasterDetailBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Default Apps".translated)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                Text(
                    "Choose which installed application opens web links, email, PDFs, archives and plain text."
                        .translated
                )
                .font(.system(size: 12.5, weight: .regular))
                .foregroundColor(ManagerSurface.secondaryText)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(displayedDefaultAppBindings) { binding in
                        defaultAppRoleRow(binding)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            if defaultAppBindings.isEmpty {
                defaultAppBindings = await engine.loadDefaultAppBindings()
            }
        }
    }

    private var displayedDefaultAppBindings: [DefaultAppBinding] {
        let query = effectiveSearchText
        guard !query.isEmpty else { return defaultAppBindings }
        return defaultAppBindings.filter { binding in
            binding.role.rawValue.translated.localizedCaseInsensitiveContains(query)
                || (binding.currentHandler?.displayName.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private func defaultAppRoleRow(_ binding: DefaultAppBinding) -> some View {
        HStack(spacing: 14) {
            IconTileBadge(
                symbol: binding.role.symbolName,
                primary: ModuleTheme.apps.primaryAccent,
                secondary: ModuleTheme.apps.secondaryAccent,
                size: 38
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(binding.role.rawValue.translated)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)
                Text(binding.role.subtitle.translated)
                    .font(.system(size: 11.5))
                    .foregroundColor(ManagerSurface.secondaryText)
                if failedDefaultAppRoles.contains(binding.role) {
                    Text("The default app did not change.".translated)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Palette.hex(0xFBBF24))
                }
            }

            Spacer()

            Menu {
                ForEach(binding.candidates) { option in
                    Button {
                        selectDefaultApp(option.bundleURL, binding: binding)
                    } label: {
                        if option.bundleURL == binding.currentHandler?.bundleURL {
                            Label(option.displayName, systemImage: "checkmark")
                        } else {
                            Text(verbatim: option.displayName)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if let current = binding.currentHandler {
                        Image(nsImage: icons.icon(forFile: current.bundleURL.path))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 20, height: 20)
                        Text(verbatim: current.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(ManagerSurface.primaryText)
                    } else {
                        Text("None".translated)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(ManagerSurface.mutedText)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(clarifyMagenta)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                )
                .contentShape(Rectangle())
            }
            .plainMenuStyle()
            .disabled(binding.candidates.isEmpty || changingDefaultAppRole != nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(ManagerSurface.divider, lineWidth: 1)
        )
    }

    /// Asks for `bundleURL` to open `binding`'s role, one change at a time; the rows then show what macOS says, and the
    /// row says so when the change did not take.
    func selectDefaultApp(_ bundleURL: URL, binding: DefaultAppBinding) {
        guard changingDefaultAppRole == nil else { return }
        changingDefaultAppRole = binding.role
        Task {
            let result = await AppsListing.changingDefaultApp(bundleURL, binding: binding, engine: engine)
            if let bindings = result.bindings { defaultAppBindings = bindings }
            if result.failed {
                failedDefaultAppRoles.insert(binding.role)
            } else {
                failedDefaultAppRoles.remove(binding.role)
            }
            changingDefaultAppRole = nil
        }
    }
}
