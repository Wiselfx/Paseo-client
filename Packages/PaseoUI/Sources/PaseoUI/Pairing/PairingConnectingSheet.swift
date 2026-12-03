#if canImport(UIKit)
import SwiftUI

/// A minimal wait surface for a pairing link that connects with no question (an exact saved
/// host). Without it a direct link would connect with nothing on screen.
public struct PairingConnectingSheet: View {
    public let host: String

    public init(host: String) {
        self.host = host
    }

    public var body: some View {
        SheetScaffold("Connecting", detents: .medium) {
            VStack(spacing: Space.md) {
                ProgressView()
                Text("Connecting to \(host)…")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, Space.lg)
            .accessibilityElement(children: .combine)
        }
    }
}
#endif
