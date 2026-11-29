#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// Settings → Host → Plugins → one installed plugin. Upstream's plugin page
/// (`app/settings/hosts/[serverId]/plugins/[pluginId]/index.tsx`) hosts the plugin's own settings
/// screens; those are plugin-supplied components, and the client runtime that renders them is
/// deferred (SN29). This page carries the management side of that page: the plugin's identity and
/// the stdout/stderr tail the daemon captured for it (`plugin.logs.get`, gated by
/// `features.pluginLogs`).
struct PluginSettingsPage: View {
    let session: HostSession
    let pluginID: String

    private var install: PluginInstallStore { session.pluginInstall }
    private var logs: PluginLogsStore { session.pluginLogs }
    private var plugin: PluginListItem? { install.plugin(id: pluginID) }
    private var supportsLogs: Bool { logs.isSupported }

    var body: some View {
        PageList {
            if let plugin {
                PluginSettingsDetailsSection(plugin: plugin)
                if supportsLogs {
                    PluginLogsSection(
                        phase: logs.phase,
                        entries: logs.entries,
                        onRefresh: refreshLogs
                    )
                }
            } else {
                Section {
                    EmptyState(
                        title: "Plugin not found",
                        message: "This plugin is no longer installed on this host."
                    )
                    .frame(minHeight: 160)
                    .panelRow(Palette.background)
                }
            }
        }
        .inlinePageTitle(plugin?.displayName ?? "Plugin")
        .task(id: pluginID) {
            logs.update(serverInfo: session.serverInfo)
            await loadLogs()
        }
        .refreshable { await loadLogs() }
    }

    private func loadLogs() async {
        guard supportsLogs else { return }
        await logs.load(pluginID: pluginID)
    }

    private func refreshLogs() {
        Task { await loadLogs() }
    }
}

// MARK: - Details

/// Where the plugin came from and what the host says about it. A plugin installed from a source
/// has no listing page, so this is the only place its identity is shown.
private struct PluginSettingsDetailsSection: View {
    let plugin: PluginListItem

    var body: some View {
        Section {
            ListRow(title: "ID", accessory: .value(plugin.id)).panelRow()
            if let installation = plugin.installation {
                ListRow(
                    title: "Source",
                    accessory: .value(PluginSources.formatInstallation(installation))
                )
                .panelRow()
            } else if !plugin.path.isEmpty {
                ListRow(title: "Path", accessory: .value(plugin.path)).panelRow()
            }
            ListRow(title: "Status", accessory: .value(statusLabel)).panelRow()
            if let error = plugin.error {
                InlineBanner(.failure, title: "Plugin failed to load", message: error)
                    .panelRow(Palette.background)
            }
        } header: {
            PageSectionHeader("Details")
        }
    }

    private var statusLabel: String {
        switch plugin.status {
        case .running: "Running"
        case .disabled: "Disabled"
        case .failed: "Failed"
        case .unknown: "Unknown"
        }
    }
}

// MARK: - Logs

/// `plugin.logs.get`'s bounded tail. The daemon keeps the last 500 lines (up to 256 KiB, each line
/// capped at 16 KiB) oldest first, so this reads it again on every open and on Refresh.
private struct PluginLogsSection: View {
    let phase: PluginLogsStore.Phase
    let entries: [PluginLogEntry]
    let onRefresh: () -> Void

    var body: some View {
        Section {
            PluginLogsContent(phase: phase, entries: entries, onRefresh: onRefresh)
        } header: {
            PluginLogsHeader(isRefreshing: phase == .loading, onRefresh: onRefresh)
        } footer: {
            Text("The host keeps only the plugin's most recent output.")
        }
    }
}

private struct PluginLogsHeader: View {
    let isRefreshing: Bool
    let onRefresh: () -> Void

    var body: some View {
        HStack(spacing: Space.sm) {
            PageSectionHeader("Logs")
            if isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Refreshing logs")
            } else {
                Button("Refresh", systemImage: "arrow.clockwise", action: onRefresh)
                    .font(.paseo(.footnote, weight: .semibold))
                    .foregroundStyle(Palette.accentInk)
                    .buttonStyle(.plain)
                    .frame(minWidth: Metrics.hitSize, minHeight: Metrics.hitSize)
                    .contentShape(.rect)
            }
        }
        .textCase(nil)
    }
}

/// The section's four states: loading, the entries, an empty tail, and a read failure. A host that
/// predates `pluginLogs` never shows this section at all.
private struct PluginLogsContent: View {
    let phase: PluginLogsStore.Phase
    let entries: [PluginLogEntry]
    let onRefresh: () -> Void

    var body: some View {
        switch phase {
        case .idle, .loading:
            if entries.isEmpty {
                LoadingState("Loading logs…")
                    .frame(height: 120)
                    .panelRow(Palette.background)
            } else {
                rows
            }
        case .ready:
            if entries.isEmpty {
                EmptyState(
                    systemImage: "text.alignleft",
                    title: "No plugin output yet",
                    message: "Output the plugin prints while it runs appears here."
                )
                .frame(minHeight: 140)
                .panelRow(Palette.background)
            } else {
                rows
            }
        case .failed(let message):
            InlineBanner(
                .failure, title: "Unable to load plugin logs", message: message,
                action: ("Refresh", onRefresh)
            )
            .panelRow(Palette.background)
        case .unsupported:
            EmptyView()
        }
    }

    private var rows: some View {
        ForEach(entries) { entry in
            PluginLogEntryRow(entry: entry)
        }
    }
}

/// One captured line: its stream and host timestamp above the message. stderr is the failure ink,
/// so an error reads apart from normal output. Sequence identifies the line, not its position: the
/// daemon drops the oldest lines once the tail is full.
private struct PluginLogEntryRow: View {
    let entry: PluginLogEntry

    private var streamLabel: String {
        switch entry.stream {
        case .stdout: "stdout"
        case .stderr: "stderr"
        case .unknown: "output"
        }
    }

    private var streamColor: Color {
        entry.stream == .stderr ? Palette.failureInk : Palette.secondaryInk
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Text(streamLabel)
                    .font(.paseo(.codeCaption, weight: .semibold))
                    .foregroundStyle(streamColor)
                Text(entry.timestamp)
                    .font(.paseo(.codeCaption))
                    .foregroundStyle(Palette.tertiaryInk)
                    .lineLimit(1)
            }
            Text(entry.message)
                .font(.paseo(.codeCaption))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
        .panelRow()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(streamLabel) at \(entry.timestamp): \(entry.message)")
    }
}
#endif
