#if canImport(UIKit)
import SwiftUI

/// The selected row's plate. It sits inside the row button's label, so it can read
/// `\.claudeRowPressed`: pressing the selected row deepens the plate, because the pressed wash
/// has the same colour and shape and would otherwise show nothing.
struct SidebarSelectedPlate: View {
    let highlighted: Bool

    @Environment(\.claudeRowPressed) private var pressed

    var body: some View {
        ZStack {
            Palette.chip.opacity(highlighted ? 1 : 0)
            Palette.ink.opacity(highlighted && pressed ? 0.06 : 0)
        }
        .clipShape(.rect(cornerRadius: Radius.md))
    }
}
#endif
