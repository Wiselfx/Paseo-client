#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// General → Notifications → Plugins (SN18): the per-device switch that lets installed plugins
/// send notifications, then one mute switch per plugin. Source: `notifications-section.tsx`
/// (the plugins `SettingsSection`), `notifications-model.ts` (`collectNotificationPlugins`,
/// `setNotificationPluginMuted`) and upstream `notification-preferences.ts`
/// (`plugins.enabled`, `plugins.muted`).
///
/// The rows come from the host's configured plugins unioned with the muted IDs, so a plugin
/// removed after being muted still has a switch to unmute. The section never turns plugins on
/// for the user: the daemon's own `pluginsEnabled` config is a separate host setting.
struct PluginNotificationsSection: View {
    let session: HostSession

    /// The master toggle lives in `GeneralNotificationsSection`; reading the same key here dims
    /// and disables the plugin controls exactly while notifications are paused, like upstream's
    /// sub-card.
    @AppStorage(AttentionNotificationKeys.enabled) private var notificationsEnabled = true
    @AppStorage(AttentionNotificationKeys.Plugin.enabledKey) private var pluginsEnabled = true

    /// Muted plugin IDs, loaded from the shared preferences before first paint so a muted plugin
    /// never flashes as on. Writes go through `onChange`.
    @State private var mutedPluginIds: Set<String>

    init(session: HostSession) {
        self.session = session
        _mutedPluginIds = State(
            initialValue: Set(AttentionNotificationKeys.Plugin.muted()))
    }

    private var install: PluginInstallStore { session.pluginInstall }

    private var entries: [PluginNotificationEntry] {
        AttentionNotificationKeys.Plugin.entries(
            installed: install.plugins.map { (id: $0.id, name: $0.name) },
            muted: Array(mutedPluginIds))
    }

    private var showEmptyRow: Bool { pluginsEnabled && entries.isEmpty }
    private var showPluginRows: Bool { pluginsEnabled && !entries.isEmpty }

    var body: some View {
        Section {
            ListRow(
                title: "Plugin notifications",
                subtitle: "Allow installed plugins to send notifications",
                accessory: .toggle($pluginsEnabled)
            )
            .panelRow()
            .opacity(notificationsEnabled ? 1 : 0.5)
            .disabled(!notificationsEnabled)
            // The accessory toggle is built with an empty, hidden label, so without this the
            // switch would be announced as an unlabeled control. Match upstream's
            // `accessibilityLabel` on the switch.
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Plugin notifications")
            .accessibilityIdentifier("settings.notifications.plugins.enabled")

            if showEmptyRow {
                emptyRow
            }
            if showPluginRows {
                ForEach(entries) { entry in
                    ListRow(
                        title: entry.label,
                        subtitle: entry.label == entry.id ? nil : entry.id,
                        accessory: .toggle(muteToggle(for: entry.id))
                    )
                    .panelRow()
                    .opacity(notificationsEnabled ? 1 : 0.5)
                    .disabled(!notificationsEnabled)
                    // Name the switch after its plugin; the accessory toggle itself has no label.
                    // Upstream labels each plugin switch with the plugin's display label.
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(entry.label)
                    .accessibilityIdentifier("settings.notifications.plugins.\(entry.id)")
                }
            }
        } header: {
            Text("Plugins")
        }
        .task {
            install.update(serverInfo: session.serverInfo)
            await install.loadIfNeeded()
        }
        .onChange(of: mutedPluginIds) { _, ids in
            AttentionNotificationKeys.Plugin.setMuted(ids)
        }
    }

    /// Upstream's empty state is a hint row, not a control. It shows only while plugin
    /// notifications are on, so the section reads as "nothing installed yet".
    private var emptyRow: some View {
        Text("Installed plugins appear here so you can mute them individually")
            .font(.paseo(.footnote))
            .foregroundStyle(Palette.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 44)
            .panelRow()
            .opacity(notificationsEnabled ? 1 : 0.5)
            .accessibilityIdentifier("settings.notifications.plugins.empty")
    }

    /// The switch is on while the plugin is not muted, matching upstream's `value={!muted}`.
    private func muteToggle(for pluginID: String) -> Binding<Bool> {
        Binding(
            get: { !mutedPluginIds.contains(pluginID) },
            set: { isOn in
                if isOn {
                    mutedPluginIds.remove(pluginID)
                } else {
                    mutedPluginIds.insert(pluginID)
                }
            })
    }
}
#endif
