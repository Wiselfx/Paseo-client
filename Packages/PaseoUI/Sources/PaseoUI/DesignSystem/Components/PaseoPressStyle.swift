#if canImport(UIKit)
import SwiftUI

/// The press for text and icon controls (DESIGN.md §2): the label dims to
/// `Metrics.pressedOpacity` on touch-down, in the same frame, through the feedback token.
/// Full-width rows use `PressableRowStyle`; cards, tiles and chips use `PaseoCardButtonStyle`.
struct PaseoPressStyle: ButtonStyle {
    /// The opacity a held control dims to. Defaults to `Metrics.pressedOpacity`; a control that
    /// needs a gentler dim (a dense pill) passes its own.
    var pressedOpacity: Double = Metrics.pressedOpacity
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        // Disabled reads as disabled (0.4), never as pressed. The release rides the same
        // feedback transaction, so a 250 ms press never reads as lag.
        let opacity: Double
        if !isEnabled {
            opacity = 0.4
        } else if configuration.isPressed {
            opacity = pressedOpacity
        } else {
            opacity = 1
        }
        return configuration.label
            .opacity(opacity)
            .contentShape(.rect)
            .animation(
                Motion.feedback.resolved(reduceMotion: reduceMotion),
                value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PaseoPressStyle {
    /// Text and icon controls: dims on touch-down.
    static var paseoPress: PaseoPressStyle { PaseoPressStyle() }

    /// The same press at a custom depth (e.g. `0.85` on a dense pill).
    static func paseoPress(pressedOpacity: Double) -> PaseoPressStyle {
        PaseoPressStyle(pressedOpacity: pressedOpacity)
    }
}
#endif
