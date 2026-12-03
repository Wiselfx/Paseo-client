#if canImport(UIKit)
import SwiftUI

/// The press for a permission answer pill: the filled pill dims to 85 % on touch-down, in the
/// same frame, through the feedback token. `PaseoPressStyle`'s 60 % is for text and icon
/// controls; on a filled approve/deny pill it reads as disabled, so the pill uses the same 85 %
/// rule as `PrimaryButtonStyle` and `SecondaryButtonStyle`.
struct PermissionPillPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(.rect)
            .animation(
                Motion.feedback.resolved(reduceMotion: reduceMotion),
                value: configuration.isPressed)
    }
}
#endif
