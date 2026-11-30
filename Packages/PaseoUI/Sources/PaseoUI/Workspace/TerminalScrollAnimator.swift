#if canImport(UIKit)
import QuartzCore
import SwiftTerm
import UIKit

/// Glides a terminal's viewport to the newest line: an ease-out over a fraction of a second,
/// driven at the display's cadence (up to 120 Hz), and handed back the moment a finger lands.
///
/// SwiftTerm scrolls by rows, so each frame moves the viewport to the eased position between where
/// it started and the bottom. A long scrollback therefore reads as a fast, decelerating scroll, not
/// a cut.
@MainActor
final class TerminalScrollAnimator: NSObject {
    /// `Motion.glide`'s duration, for a UIKit-driven scroll.
    static let duration: CFTimeInterval = 0.3

    private weak var view: TerminalView?
    private var link: CADisplayLink?
    private var startTime: CFTimeInterval = 0
    private var startPosition = 0.0

    /// Scrolls to the newest line. Without animation (Reduce Motion, VoiceOver), or with nothing
    /// to scroll, it lands at once.
    func scrollToBottom(of view: TerminalView, animated: Bool) {
        cancel()
        let from = view.scrollPosition
        guard animated, view.canScroll, from < 0.999 else {
            view.scroll(toPosition: 1)
            return
        }
        self.view = view
        startPosition = from
        startTime = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func cancel() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let view else {
            cancel()
            return
        }
        // A finger on the terminal wins.
        if view.isTracking || view.isDragging {
            cancel()
            return
        }
        let t = min(1, (CACurrentMediaTime() - startTime) / Self.duration)
        // Ease-out quart: fast start, long soft landing.
        let eased = 1 - pow(1 - t, 4)
        view.scroll(toPosition: startPosition + (1 - startPosition) * eased)
        if t >= 1 {
            view.scroll(toPosition: 1)
            cancel()
        }
    }
}
#endif
