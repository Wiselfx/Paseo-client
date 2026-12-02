#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The "Full access" / "Read-only" / "N scopes" pill from upstream `scope-summary.ts`.
struct ConnectedScopePill: View {
    let permissions: [DaemonPermission]

    var body: some View {
        Text(
            ConnectedClientsFormat.scopeLabel(
                ConnectedClientsFormat.summarize(permissions))
        )
        .font(.paseo(.caption2, weight: .semibold))
        .foregroundStyle(Palette.secondaryInk)
        .padding(.horizontal, Space.sm)
        .padding(.vertical, 3)
        .background(Palette.chip, in: .capsule)
    }
}
#endif
