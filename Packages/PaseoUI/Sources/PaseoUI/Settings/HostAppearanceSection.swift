#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Appearance: the host's name, icon, colour and sidebar badge, with a live
/// preview of the badge. Rename is the only per-host label.
///
/// Upstream `screens/settings/host-appearance-section.tsx`. A change writes only this device's
/// saved-host record; none of it is sent to the daemon.
struct HostAppearanceSection: View {
    let host: HostSwitchEntry
    /// The connected daemon's `server_info.machineKind`, which feeds the Auto icon. Only the
    /// session's current host reports one, so other saved hosts get nil and fall back to server.
    let detectedMachineKind: String?

    @Environment(\.hostSwitch) private var context

    @State private var renaming = false
    @State private var renameText = ""

    private var selectedIcon: HostIcon? { host.appearance.chosenIcon }
    private var detectedIcon: HostIcon? { HostAppearance.normalizeIcon(detectedMachineKind) }
    private var resolvedIcon: HostIcon {
        host.appearance.resolvedIcon(detectedMachineKind: detectedMachineKind)
    }
    /// No local daemon on iOS, so an untouched host defaults to showing its name.
    private var badgeDisplay: HostBadgeDisplay {
        host.appearance.resolvedBadgeDisplay(isLocalHost: false)
    }

    private var iconTitle: String {
        selectedIcon?.displayName ?? autoIconTitle
    }

    /// Upstream `autoIconLabel`: name the detected machine when the daemon told us one.
    private var autoIconTitle: String {
        guard let detectedIcon else { return "Auto" }
        return "Auto (\(detectedIcon.displayName))"
    }

    private var iconSelection: Binding<String?> {
        Binding(
            get: { host.appearance.icon },
            set: { name in
                context?.setHostIcon(host.id, HostAppearance.normalizeIcon(name))
            })
    }

    private var colorSelection: Binding<HostColor> {
        Binding(
            get: { host.appearance.color },
            set: { color in
                context?.setHostColor(host.id, color)
            })
    }

    private var badgeSelection: Binding<HostBadgeDisplay> {
        Binding(
            get: { badgeDisplay },
            set: { display in
                context?.setHostBadgeDisplay(host.id, display)
            })
    }

    var body: some View {
        Section {
            HostAppearanceNameRow(label: host.label) {
                renameText = host.label
                renaming = true
            }
            .panelRow()
            .sheet(isPresented: $renaming) {
                RenameHostSheet(
                    text: $renameText,
                    onSave: saveRename,
                    onClose: { renaming = false })
            }

            HostAppearanceMenuRow(
                "Icon", value: iconTitle,
                leading: HostIconGlyph(icon: resolvedIcon, color: host.appearance.color)
            ) {
                Picker("Icon", selection: iconSelection) {
                    Label {
                        Text(autoIconTitle)
                    } icon: {
                        HostIconGlyph(
                            icon: detectedIcon ?? .server, color: host.appearance.color,
                            size: .small)
                    }
                    .tag(Optional<String>.none)
                    ForEach(HostIcon.allCases) { icon in
                        Label {
                            Text(icon.displayName)
                        } icon: {
                            HostIconGlyph(
                                icon: icon, color: host.appearance.color, size: .small)
                        }
                        .tag(Optional(icon.rawValue))
                    }
                }
                .pickerStyle(.inline)
            }
            .accessibilityIdentifier("settings.hosts.appearance.icon")

            HostAppearanceMenuRow(
                "Color", value: host.appearance.color.displayName,
                leading: HostColorSwatch(color: host.appearance.color)
            ) {
                Picker("Color", selection: colorSelection) {
                    ForEach(HostColor.allCases) { color in
                        Label {
                            Text(color.displayName)
                        } icon: {
                            HostColorSwatch(color: color)
                        }
                        .tag(color)
                    }
                }
                .pickerStyle(.inline)
            }
            .accessibilityIdentifier("settings.hosts.appearance.color")

            HostAppearanceMenuRow(
                "Sidebar badge", value: badgeDisplay.displayName, leading: EmptyView()
            ) {
                Picker("Sidebar badge", selection: badgeSelection) {
                    ForEach(HostBadgeDisplay.allCases) { display in
                        Text(display.displayName).tag(display)
                    }
                }
                .pickerStyle(.inline)
            }
            .accessibilityIdentifier("settings.hosts.appearance.badge")

            HostBadgePreview(
                label: host.label, color: host.appearance.color,
                icon: resolvedIcon, display: badgeDisplay)
        } header: {
            Text("Appearance")
        }
    }

    private func saveRename() {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed != host.label { context?.renameHost(host.id, trimmed) }
        renaming = false
    }
}

/// The Name row: the current label and the pencil that opens the rename sheet.
private struct HostAppearanceNameRow: View {
    let label: String
    let onRename: () -> Void

    var body: some View {
        HStack(spacing: Space.md) {
            Text("Name")
                .font(.paseo(.body))
                .foregroundStyle(Palette.ink)
            Spacer(minLength: Space.sm)
            Text(label)
                .font(.paseo(.body))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
                .truncationMode(.tail)
            Button("Rename host", systemImage: "pencil", action: onRename)
                .labelStyle(.iconOnly)
                .font(.glyph(.small, weight: .regular))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .accessibilityIdentifier("settings.hosts.rename")
        }
        .padding(.leading, Space.lg)
        .padding(.trailing, Space.xs)
        .frame(minHeight: 52)
    }
}

/// A settings row whose whole trailing value opens a menu. The label shows the current choice,
/// optionally preceded by the glyph or swatch involved, so the row previews the setting itself.
private struct HostAppearanceMenuRow<MenuContent: View, Leading: View>: View {
    private let title: String
    private let value: String
    private let leading: Leading
    private let menu: MenuContent

    init(
        _ title: String, value: String, leading: Leading,
        @ContentBuilder menu: () -> MenuContent
    ) {
        self.title = title
        self.value = value
        self.leading = leading
        self.menu = menu()
    }

    var body: some View {
        Menu {
            menu
        } label: {
            HStack(spacing: Space.md) {
                Text(title)
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: Space.sm)
                leading
                Text(value)
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.glyph(.small, weight: .semibold))
                    .foregroundStyle(Palette.tertiaryInk)
            }
            .padding(.horizontal, Space.lg)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("\(title), \(value)")
        .panelRow()
    }
}

/// The sidebar surface exactly as the row will draw it: a sample workspace title above the
/// host badge. Hidden draws the title alone, which is what the sidebar will do.
private struct HostBadgePreview: View {
    let label: String
    let color: HostColor
    let icon: HostIcon
    let display: HostBadgeDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("my-workspace")
                .font(.paseo(.body))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
            if display != .hidden {
                HostBadgeView(
                    label: label, color: color, icon: icon, showLabel: display == .name)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(Palette.sidebar)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sidebar badge preview")
        .accessibilityIdentifier("settings.host.appearance.preview")
        .panelRow(Palette.sidebar)
    }
}
#endif
