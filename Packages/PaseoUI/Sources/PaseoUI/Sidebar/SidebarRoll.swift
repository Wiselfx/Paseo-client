#if canImport(UIKit)
import SwiftUI

/// The height roll for a project's workspace rows, measured naturally. The frame uses the
/// disclosure token (size/layout), the opacity uses fade, and the rows stay mounted through the
/// collapse so they leave by the same path they entered. A collapsed idle roll builds nothing
/// (P5 finding #3).
struct SidebarRoll<Content: View>: View {
    let expanded: Bool
    @ViewBuilder var content: () -> Content

    /// The last measured content height, remembered across collapses so an expanded roll has
    /// an animation target before its first measurement lands (P5 finding #3).
    @State private var contentHeight: CGFloat = 0
    /// Rows stay in the tree through the collapse; they unmount only after the roll finishes.
    @State private var mounted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = PaseoPerf.body("SidebarRoll")
        let _ = PaseoPerf.why(Self.self)
        contentOrEmpty
            .frame(height: expanded ? contentHeight : 0, alignment: .top)
            .clipped()
            // The height roll is motion. The disclosure token is nil under Reduce Motion, so the
            // frame changes without animating; the fade below still animates opacity.
            .animation(
                Motion.disclosure.resolved(reduceMotion: reduceMotion), value: expanded)
            .opacity(expanded ? 1 : 0)
            .animation(Motion.fade.resolved(reduceMotion: reduceMotion), value: expanded)
            .task(id: expanded) {
                if expanded {
                    mounted = true
                } else {
                    if !reduceMotion {
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                    guard !Task.isCancelled else { return }
                    mounted = false
                }
            }
    }

    /// The content renders while expanded or while the collapse animation runs. The height is
    /// measured only while a roll is (or was) expanded and cached for the next one.
    @ViewBuilder private var contentOrEmpty: some View {
        if expanded || mounted {
            content()
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { newHeight in
                    contentHeight = newHeight
                }
        }
    }
}
#endif
