#if canImport(UIKit)
import SwiftUI

/// A plain navigation row that warms its destination on press-in, not on tap-up (d131b54230).
///
/// A `TapGesture` ends with the finger, at the same moment navigation begins, so a prefetch
/// started there has no head start over the destination's own `onAppear` load. A `ButtonStyle`
/// reports `isPressed` when the finger goes down and cancels that press when the gesture turns
/// into a scroll, so the warm happens on touch-down and a scroll through the list does not warm
/// every row it crosses.
struct PressInWarmStyle: ButtonStyle {
    let warm: @MainActor () -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed { warm() }
            }
    }
}
#endif
