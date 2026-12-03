#if canImport(UIKit)
import SwiftUI

/// The press for text and icon controls (DESIGN.md §2): the label dims to
/// `Metrics.pressedOpacity` on touch-down, in the same frame, through the feedback token.
/// Full-width rows use `PressableRowStyle`; cards, tiles and chips use `PaseoCardButtonStyle`.
struct PaseoPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? Metrics.pressedOpacity : 1)
            .contentShape(.rect)
            .animation(
                Motion.feedback.resolved(reduceMotion: reduceMotion),
                value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PaseoPressStyle {
    /// Text and icon controls: dims on touch-down.
    static var paseoPress: PaseoPressStyle { PaseoPressStyle() }
}
#endif
