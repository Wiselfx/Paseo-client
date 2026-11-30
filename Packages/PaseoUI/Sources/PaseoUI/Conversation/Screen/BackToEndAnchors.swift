#if canImport(UIKit)
import SwiftUI

/// Where the bottom chrome starts, published by the chrome and read by "Back to the end".
///
/// The button must sit a fixed gap above what is on screen above the composer's card, wherever
/// that is: the card itself, a menu or the queue stacked on it, or the tracks pills. Those move
/// with the keyboard, with the composer's growth and with the pills, so the button reads them as
/// anchors resolved in its own overlay. That is geometry, not state: nothing is written back, and
/// nothing is measured by hand.
struct BackToEndAnchors {
    /// The composer: its card plus whatever stacks on it (menus, the queue).
    var composer: Anchor<CGRect>?
    /// The pills row of the tracks strip. Empty (zero width) when the strip has no pill.
    var pills: Anchor<CGRect>?
}

struct BackToEndAnchorKey: PreferenceKey {
    // `Anchor` is not known to be Sendable; the value is never mutated through the key.
    nonisolated(unsafe) static var defaultValue = BackToEndAnchors()

    static func reduce(value: inout BackToEndAnchors, nextValue: () -> BackToEndAnchors) {
        let next = nextValue()
        if let composer = next.composer { value.composer = composer }
        if let pills = next.pills { value.pills = pills }
    }
}

extension BackToEndAnchors {
    /// The y of the highest thing the button must clear, in `proxy`'s space, or nil before the
    /// chrome has reported. A strip with no pill is empty space and does not count: the button
    /// may sit just above the card then.
    func clearanceTop(in proxy: GeometryProxy) -> CGFloat? {
        var top: CGFloat?
        if let composer { top = proxy[composer].minY }
        if let pills {
            let rect = proxy[pills]
            if rect.width > 0 { top = min(top ?? rect.minY, rect.minY) }
        }
        return top
    }
}
#endif
