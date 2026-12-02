#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One inbound daemon link and the sessions routed through it (upstream `InboundDaemonRow`,
/// 914143e8b0). Without this, a host link would be drawn as just another "Mobile" client.
struct ConnectedInboundHostRow: View {
    let host: DaemonSessionSummary
    let routed: [DaemonSessionSummary]

    private var title: String {
        if let name = host.name, !name.isEmpty { return name }
        return "Connected host"
    }

    private var hint: String {
        var parts = ["Inbound", ConnectedClientsFormat.transportLabel(host.transport)]
        if !routed.isEmpty { parts.append("\(routed.count) routed") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                ConnectedStatusDot(socketCount: host.socketCount)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                    Text(hint)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                }
                Spacer(minLength: Space.sm)
                ConnectedScopePill(permissions: host.permissions)
            }
            ForEach(routed) { session in
                ConnectedRoutedSessionRow(session: session)
            }
            ConnectedClientPermissionsRow(permissions: host.permissions)
            if let connectedLabel = ConnectedClientsFormat.duration(host.connectedAt).map(
                ConnectedClientsFormat.durationLabel)
            {
                ConnectedClientDetailRow(label: "Connected", value: connectedLabel)
            }
            if let version = host.appVersion {
                ConnectedClientDetailRow(label: "Version", value: version)
            }
            if host.socketCount == 0 {
                ConnectedClientDetailRow(label: "Status", value: "Reconnecting")
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.devices.host.\(host.sessionId)")
    }
}
#endif
