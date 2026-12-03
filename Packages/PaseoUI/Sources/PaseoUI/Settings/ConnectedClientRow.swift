#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One connected client: a status dot, the name or kind, the transport and kind hint, the scope
/// pill, then permissions, connection age, version, and the reconnecting status.
struct ConnectedClientRow: View {
    let session: DaemonSessionSummary
    var viaHostName: String? = nil

    private var isCurrent: Bool { session.isCurrentSession }

    private var title: String {
        if isCurrent { return "This device" }
        if let name = session.name, !name.isEmpty { return name }
        return ConnectedClientsFormat.clientKindLabel(
            session.clientType, platform: session.platform)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                ConnectedStatusDot(socketCount: session.socketCount)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                    Text(
                        ConnectedClientsFormat.sessionHint(
                            session, viaHostName: viaHostName)
                    )
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                }
                Spacer(minLength: Space.sm)
                ConnectedScopePill(permissions: session.permissions)
            }
            ConnectedClientPermissionsRow(permissions: session.permissions)
            if let connectedLabel = ConnectedClientsFormat.duration(session.connectedAt).map(
                ConnectedClientsFormat.durationLabel)
            {
                ConnectedClientDetailRow(label: "Connected", value: connectedLabel)
            }
            if let version = session.appVersion {
                ConnectedClientDetailRow(label: "Version", value: version)
            }
            if session.socketCount == 0 {
                ConnectedClientDetailRow(label: "Status", value: "Reconnecting")
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.devices.client.\(session.sessionId)")
    }
}
#endif
