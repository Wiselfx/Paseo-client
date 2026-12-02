#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One session routed through an inbound daemon link, nested under that host's row.
struct ConnectedRoutedSessionRow: View {
    let session: DaemonSessionSummary

    private var title: String {
        if session.isCurrentSession { return "This device" }
        if let name = session.name, !name.isEmpty { return name }
        return ConnectedClientsFormat.clientKindLabel(
            session.clientType, platform: session.platform)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.ink)
                Text("Routed session")
                    .font(.paseo(.caption2))
                    .foregroundStyle(Palette.captionInk)
            }
            Spacer(minLength: Space.sm)
            ConnectedScopePill(permissions: session.permissions)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.devices.routed.\(session.sessionId)")
    }
}
#endif
