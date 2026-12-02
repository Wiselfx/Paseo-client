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
        // The caret is painted with the foreground, which is also the cursor colour reported to
        // the host: one source of truth for the palette the terminal shows and the one it claims.
        view.caretColor = UIColor(Palette.ink).resolvedColor(with: traits)
        if paletteChanged {
            view.installColors(PaseoTerminalPalette.colors(for: traits.userInterfaceStyle))
        }
        coordinator.paletteDidChange()
    }

    /// The palette this terminal paints for `traits`, as the hex colours the daemon reports to
    /// OSC 10/11/12 queries, DSR 996/997 and COLORFGBG. Pure black resolves to its own ink/panel.
    static func defaultColors(for traits: UITraitCollection) -> TerminalDefaultColors {
        let ink = Self.hex(UIColor(Palette.ink).resolvedColor(with: traits))
        let panel = Self.hex(UIColor(Palette.panel).resolvedColor(with: traits))
        return TerminalDefaultColors(foreground: ink, background: panel, cursor: ink)
    }

    /// The palette for a SwiftUI view's appearance environment, for a terminal created before any
    /// terminal view exists. The traits are built on a probe view, the same way the views set them.
    static func defaultColors(
        style: UIUserInterfaceStyle, pureBlack: Bool, themeChoice: ClaudeAppearance
    ) -> TerminalDefaultColors {
        let probe = UIView()
        probe.traitOverrides.userInterfaceStyle = style
        probe.traitOverrides[PureBlackTrait.self] = pureBlack
        probe.traitOverrides[ThemeChoiceTrait.self] = themeChoice
        probe.updateTraitsIfNeeded()
        return defaultColors(for: probe.traitCollection)
    }

    private static func hex(_ color: UIColor) -> String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return "#000000"
        }
        func channel(_ value: CGFloat) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        let packed = (channel(red) << 16) | (channel(green) << 8) | channel(blue)
        let digits = String(packed, radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: max(0, 6 - digits.count)) + digits
    }
}
#endif
