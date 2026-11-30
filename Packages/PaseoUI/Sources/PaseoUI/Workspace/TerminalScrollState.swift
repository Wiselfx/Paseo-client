#if canImport(UIKit)
import Observation

/// Where a terminal's viewport sits relative to the live output, for the jump-to-latest pill.
///
/// The coordinator writes it from SwiftTerm's `scrolled` callback and from live output; the pill
/// reads it. It only changes when the answer changes, so reading output never re-evaluates the
/// terminal's SwiftUI wrapper.
@MainActor @Observable
final class TerminalScrollState {
    /// The viewport is in the scrollback, above the newest line.
    private(set) var isScrolledBack = false
    /// Output arrived while the viewport was scrolled back.
    private(set) var hasNewOutput = false
    /// Scrolls the emulator to the newest line; set by the coordinator.
    @ObservationIgnored var jump: () -> Void = {}

    /// A viewport position report: `position` is SwiftTerm's 0 (top) ... 1 (bottom) fraction and
    /// `canScroll` says whether there is any history to be above.
    func update(position: Double, canScroll: Bool) {
        let scrolledBack = canScroll && position < 0.999
        if scrolledBack != isScrolledBack { isScrolledBack = scrolledBack }
        if !scrolledBack, hasNewOutput { hasNewOutput = false }
    }

    /// Live output was parsed.
    func noteOutput() {
        if isScrolledBack, !hasNewOutput { hasNewOutput = true }
    }

    func reset() {
        if isScrolledBack { isScrolledBack = false }
        if hasNewOutput { hasNewOutput = false }
    }
}
#endif
