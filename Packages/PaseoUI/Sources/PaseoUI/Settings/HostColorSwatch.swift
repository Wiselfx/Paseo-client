#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One identity hue as a filled circle. `.none` draws the empty ring the picker uses for the
/// default. Upstream `ColorSwatch` in `settings/host-appearance-section.tsx`.
struct HostColorSwatch: View {
    let color: HostColor
    var size: CGFloat = 18

    var body: some View {
        Circle()
            .fill(color.hostFill)
            .overlay {
                Circle()
                    .strokeBorder(Palette.divider, lineWidth: 1)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
#endif
