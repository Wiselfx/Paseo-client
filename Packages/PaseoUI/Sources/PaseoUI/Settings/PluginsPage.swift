#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// Settings → Host → Plugins: the on/off controls. The host-wide switch gates every configured
/// plugin; each installed plugin has its own switch beside its row. Upstream:
/// `plugins-page.tsx` (`globalTitle`/`globalHint`) before the gallery rewrite, and
/// `gallery/installed-tab.tsx` for the per-row switches after it.
///
/// Plugins are off unless the user turns them on, and they run unsandboxed on the host and inside
/// the app, so the warning comes before the switch.
struct PluginsGlobalSwitchSection: View {
    let session: HostSession

    @Environment(\.toast) private var toast

    private var install: PluginInstallStore { session.pluginInstall }
    private var hostSettings: HostSettingsStore { session.hostSettings }

    /// Upstream reads `config?.pluginsEnabled === true`, so an older daemon without the key reads
    /// as off rather than unknown.
    private var isOn: Bool { hostSettings.config?.pluginsEnabled == true }

    /// The switch waits for a config read and for its own write; the install store's write flag
    /// keeps a second toggle from starting while the first is in flight.
    private var isBusy: Bool {
        hostSettings.config == nil || hostSettings.isSaving || install.isSavingPluginsEnabled
    }

    var body: some View {
        Section {
            InlineBanner(
                .warning, title: "Plugins are trusted code",
                message:
                    "They run on this host and inside the app without isolation. Install only code you trust."
            )
            .panelRow(Palette.background)
            // Without a config read the switch has no value to show and stays disabled; say why
            // and offer the retry instead of leaving a dead control (`AgentsPage`'s pattern).
            if case .failed(let message) = hostSettings.phase {
                InlineBanner(
                    .failure, title: "Couldn't load host settings", message: message,
                    action: ("Try again", { Task { await hostSettings.load() } })
                )
                .panelRow(Palette.background)
            }
            if let error = install.pluginsEnabledError {
                InlineBanner(
                    .failure, title: "Couldn't change plugins", message: error,
                    action: ("Dismiss", { install.clearPluginsEnabledError() })
                )
                .panelRow(Palette.background)
            }
            HStack(spacing: Space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable plugins")
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                    Text("Global switch for every configured plugin")
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { isOn },
                        set: { setEnabled($0) })
                )
                .labelsHidden()
                .tint(Palette.toggleTint)
                .disabled(isBusy)
                .accessibilityLabel("Enable plugins")
                .accessibilityIdentifier("settings.plugins.enabled")
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: Metrics.hitSize)
            .panelRow()
        }
    }

    /// Upstream says nothing about the switch itself while it moves; it reports the change with a
    /// toast, and a failed save stays visible in the banner above.
    private func setEnabled(_ enabled: Bool) {
        guard !isBusy else { return }
        Haptics.selection()
        let wasOn = install.pluginsAreOn
        Task {
            guard await install.setPluginsEnabled(enabled), wasOn != enabled else { return }
            toast?.show(enabled ? "Plugins enabled" : "Plugins disabled")
        }
    }
}

/// One installed plugin's switch. The label names the plugin and the action it will take, as
/// upstream's `accessibilityLabel` does (`"<name>: Disable"`).
struct PluginEnabledSwitch: View {
    let plugin: PluginListItem
    let isToggling: Bool
    let isLocked: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        Toggle(
            "",
            isOn: Binding(
                get: { plugin.enabled },
                set: { onToggle($0) })
        )
        .labelsHidden()
        .tint(Palette.toggleTint)
        .disabled(isToggling || isLocked)
        .accessibilityLabel("\(plugin.displayName): \(plugin.enabled ? "Disable" : "Enable")")
        .accessibilityIdentifier("settings.plugins.toggle.\(plugin.id)")
    }
}
#endif
