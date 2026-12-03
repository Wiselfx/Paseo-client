#if canImport(UIKit)
import CoreGraphics

/// The three numbers the subagent timeline's prepend compensation needs.
struct SubagentScrollMetrics: Equatable {
    var contentHeight: CGFloat
    var offsetY: CGFloat
    var viewportHeight: CGFloat
}
#endif
