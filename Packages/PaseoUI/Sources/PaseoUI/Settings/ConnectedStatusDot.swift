#if canImport(UIKit)
import SwiftUI

/// The connection dot. Colour alone never carries the state: rows with no live socket also show a
/// "Status: Reconnecting" line, so this repeats that information visually only.
struct ConnectedStatusDot: View {
    let socketCount: Int

    var body: some View {
        Circle()
            .fill(socketCount > 0 ? Palette.successInk : Palette.warning)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }
}
#endif
