#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The session's permission scopes as wire values, or "None".
struct ConnectedClientPermissionsRow: View {
    let permissions: [DaemonPermission]

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Text("Permissions")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
            Spacer(minLength: Space.sm)
            if permissions.isEmpty {
                Text("None")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.captionInk)
            } else {
                Text(permissions.map(\.wireValue).joined(separator: ", "))
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}
#endif
