#if canImport(UIKit)
import UIKit

/// The two drawers' shared geometry and material, read by `ShellContainerController`. The motion
/// lives there now: the surfaces are `UIView`s driven by one pan recognizer and one property
/// animator, so a drag never re-evaluates a SwiftUI body (UX-SPEC §1, §1.4).
enum EdgeDrawer {
    /// Touchable edge zone on each side.
    static let edgeZone: CGFloat = 24

    /// The widest the open sidebar ever gets. 75 % of a 13-inch iPad landscape (about 1024 pt)
    /// would turn the drawer into a near-full-screen sheet and leave only a quarter of the
    /// conversation, so the drawer stops here; extra width goes to the conversation. Phone
    /// portrait never reaches the cap, so its width is unchanged. Mirrors
    /// `SidebarMetrics.drawerMaxWidth` so the shell compiles on its own.
    static let drawerMaxWidth: CGFloat = 360

    /// The display's corner radius, a constant: 55 on Face ID phones. Never interpolated with
    /// progress (§1.1) — a card that covers the screen has the screen's own shape.
    static let cornerRadius: CGFloat = 55

    /// The front card's shadow: black at 10 % in light, 45 % in dark, a 24 pt blur along the
    /// leading edge (the panel casts the same way). The opacity is the token whenever the surface
    /// is on screen; it is zeroed only after a settle finishes closed (E2b §8).
    static let shadowRadius: CGFloat = 24
    static let shadowOpacityLight: Double = 0.10
    static let shadowOpacityDark: Double = 0.45
    static let leadingShadowOffset = CGSize(width: -2, height: 0)

    static func shadowOpacity(dark: Bool) -> Float {
        Float(dark ? shadowOpacityDark : shadowOpacityLight)
    }
}
#endif
