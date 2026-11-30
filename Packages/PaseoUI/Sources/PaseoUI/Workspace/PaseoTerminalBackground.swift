#if canImport(UIKit)
import PaseoStore
import QuartzCore
import SwiftTerm
import SwiftUI
import UIKit

/// The terminal's colours: the same panel fill as every other workspace tab, the app's ink for
/// default text, and the ANSI palette for the scheme, all resolved for the traits the emulator
/// currently sees (E2b §3).
///
/// SwiftTerm converts `nativeForegroundColor` to a fixed RGB value the moment it is set, so a
/// dynamic `UIColor` does not follow the scheme on its own. The ink was once set a single time in
/// `makeUIView`, which left dark-scheme text (near white) on the light panel. Every colour is now
/// re-resolved here whenever the scheme changes.
@MainActor
enum PaseoTerminalBackground {
    /// Sets the colours only when the scheme they resolve for changed: dark, light or pure
    /// black. Every other call is a two-field compare.
    static func apply(to view: TerminalView, coordinator: PaseoTerminalCoordinator) {
        let traits = view.traitCollection
        let key = PaseoTerminalCoordinator.BackgroundKey(
            style: traits.userInterfaceStyle, pureBlack: traits.pureBlack,
            themeChoice: traits.themeChoice)
        guard coordinator.appliedBackground != key else { return }
        let paletteChanged = coordinator.appliedBackground?.style != key.style
        coordinator.appliedBackground = key
        view.nativeBackgroundColor = UIColor(Palette.panel).resolvedColor(with: traits)
        view.nativeForegroundColor = UIColor(Palette.ink).resolvedColor(with: traits)
        if paletteChanged {
            view.installColors(PaseoTerminalPalette.colors(for: traits.userInterfaceStyle))
        }
    }
}
#endif
