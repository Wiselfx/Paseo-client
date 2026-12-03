#if canImport(UIKit)
/// The subagent timeline's latest scroll geometry. Held in an unobserved reference box: the
/// action writes it on every scroll frame, but `body` never reads it, so a write must not
/// invalidate the view 60 times a second. Only `retryOlder` reads it.
final class ScrollGeometryBox {
    var latest: SubagentScrollMetrics?
}
#endif
