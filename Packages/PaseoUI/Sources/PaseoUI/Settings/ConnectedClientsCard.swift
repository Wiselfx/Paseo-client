#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Devices' "Connected clients" card (upstream 914143e8b0).
///
/// Lists the host's connected clients with the scopes each holds, this device first. The card
/// has its own states for a host without `features.connectedClients`, a session without
/// `access.manage`, loading, empty and failure; on 0.17.4 it shows the update hint and asks
/// nothing.
struct ConnectedClientsCard: View {
    let session: HostSession

    private var store: ConnectedClientsStore { session.connectedClients }

    private var isOnline: Bool {
        if case .connected = session.connection { return true }
        return false
    }

    var body: some View {
        Group {
            if !isOnline {
                ConnectedClientsStateRow(
                    title: "Unable to load connected clients",
                    subtitle: "Not connected to this host.")
            } else {
                switch store.phase {
                case .unsupported:
                    ConnectedClientsStateRow(
                        title: "Update this host to view connected clients",
                        subtitle: "This host does not report connected clients yet")
                case .permissionRequired:
                    ConnectedClientsStateRow(
                        title: "Access management required",
                        subtitle: "Your session does not have permission to view connected clients")
                case .idle, .loading:
                    ConnectedClientsStateRow(title: "Loading connected clients...")
                case .failed(let message):
                    ConnectedClientsStateRow(
                        title: "Could not load connected clients", subtitle: message)
                case .ready where store.sessions.isEmpty:
                    ConnectedClientsStateRow(title: "No connected clients")
                case .ready:
                    ConnectedClientList(store: store)
                }
            }
        }
        .task {
            // Ask only once the feature is known to be present; `load()` is a no-op otherwise.
            if case .idle = store.phase, store.isSupported, store.canViewClients {
                await store.load()
            }
        }
        .accessibilityIdentifier("settings.devices.connectedClients")
    }
}

/// One state line inside the card.
private struct ConnectedClientsStateRow: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        ListRow(title: title, subtitle: subtitle)
            .panelRow()
    }
}

/// The ready state: one row per connected session, this device first.
private struct ConnectedClientList: View {
    let store: ConnectedClientsStore

    var body: some View {
        // `SessionSummary` carries a stable id, so the list keeps its identity across pushes.
        ForEach(store.orderedSessions) { session in
            ConnectedClientRow(session: session)
                .panelRow()
        }
    }
}

/// One connected client: a status dot, the name or kind, the transport and kind hint, the scope
/// pill, then permissions, connection age and version.
private struct ConnectedClientRow: View {
    let session: DaemonSessionSummary

    private var isCurrent: Bool { session.isCurrentSession }

    private var title: String {
        if isCurrent { return "This device" }
        if let name = session.name, !name.isEmpty { return name }
        return ConnectedClientsFormat.clientKindLabel(
            session.clientType, platform: session.platform)
    }

    private var scopeLabel: String {
        ConnectedClientsFormat.scopeLabel(
            ConnectedClientsFormat.summarize(session.permissions))
    }

    private var connectedLabel: String? {
        ConnectedClientsFormat.duration(session.connectedAt).map(
            ConnectedClientsFormat.durationLabel)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Circle()
                    .fill(session.socketCount > 0 ? Palette.successInk : Palette.warning)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                    Text(ConnectedClientsFormat.sessionHint(session))
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                }
                Spacer(minLength: Space.sm)
                Text(scopeLabel)
                    .font(.paseo(.caption2, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Palette.chip, in: .capsule)
            }
            permissionsRow
            if let connectedLabel {
                detailRow("Connected", connectedLabel)
            }
            if let version = session.appVersion {
                detailRow("Version", version)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.devices.client.\(session.sessionId)")
    }

    private var permissionsRow: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Text("Permissions")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
            Spacer(minLength: Space.sm)
            if session.permissions.isEmpty {
                Text("None")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.captionInk)
            } else {
                Text(session.permissions.map(\.wireValue).joined(separator: ", "))
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: Space.sm) {
            Text(label)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
            Spacer(minLength: Space.sm)
            Text(value)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.ink)
        }
    }
}
#endif
