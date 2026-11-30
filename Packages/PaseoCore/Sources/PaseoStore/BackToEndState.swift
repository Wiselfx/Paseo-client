import Foundation

/// "Back to the end" visibility (D1 §3, J3 §3).
///
/// The button is offered only when the reader is more than one stable screen above the **end of
/// the content**, and it is decided on the edges the transcript already publishes: while the
/// finger, a flick or its deceleration owns the scroll, and at rest. Never per frame.
///
/// J3 §3: the distance it is handed must be the reader's own — the gap between the end of the
/// content and the bottom of the **content** viewport, with no keyboard or composer inset in it.
/// `ChatTranscript` used to add `contentInsets.bottom` (the composer plus the keyboard), so the
/// report said "a screen further up" the moment the composer took focus, and the last decision
/// (taken before the inset changed) stuck.
///
/// Two questions, kept apart. **Offered** (`isShowing`) is the distance rule above. **Awake**
/// (`isVisible`) is whether the reader is interacting: the button is drawn from the moment a scroll
/// begins until `restDuration` after it came to rest, so it does not sit over the text while you
/// read. Both change only on events the transcript already has (a scroll beginning, a scroll
/// settling, a decision that flips), never per frame. `restGeneration` is the key of the view's
/// rest timer: every event that should restart or cancel the timer bumps it.
///
/// The state is sticky on purpose: the button stays up while a streaming answer grows the content
/// under the reader's place, and it goes away when they come back into the last screen. It also
/// survives crossing a runway (if one is left) without latching.
public struct BackToEndState: Equatable, Sendable {
    /// Whether the button is offered.
    public private(set) var isShowing = false
    /// The reader is scrolling, or stopped scrolling less than `restDuration` ago.
    public private(set) var isAwake = false
    /// A finger or its deceleration owns the scroll: the rest timer must not run.
    public private(set) var isScrolling = false
    /// Keys the view's rest timer (`.task(id:)`); bumped when a scroll begins, when one settles,
    /// and when the button becomes offered, so a stale timer is cancelled rather than raced.
    public private(set) var restGeneration = 0

    /// How long the button stays up after scrolling comes to rest (upstream's turn rail idle).
    public static let restDuration: Duration = .milliseconds(1500)

    public init() {}

    /// Offered and awake: what is drawn.
    public var isVisible: Bool { isShowing && isAwake }

    /// One decision, from the distance between the end of the content and the bottom of the
    /// visible content area. Returns true when `isShowing` changed.
    ///
    /// - Parameters:
    ///   - distanceFromContentBottom: points of content below the bottom of the visible content
    ///     area. Zero at the end, positive when the reader is above it. Inset-independent.
    ///   - screen: one stable screen: the keyboard-independent viewport height.
    ///   - isFollowing: the reader is at the live end; nothing to offer.
    @discardableResult
    public mutating func update(
        distanceFromContentBottom: CGFloat, screen: CGFloat, isFollowing: Bool
    ) -> Bool {
        let was = isShowing
        isShowing = Self.decide(
            distance: distanceFromContentBottom, screen: screen, following: isFollowing)
        if isShowing, !was {
            // Offered because the reader moved (or the content did): show it, and let the timer
            // decide when to put it away if no scroll is under way.
            isAwake = true
            restGeneration += 1
        } else if !isShowing {
            isAwake = false
        }
        return isShowing
    }

    /// A finger took the scroll: wake the button and stop the rest timer.
    public mutating func scrollBegan() {
        isAwake = true
        isScrolling = true
        restGeneration += 1
    }

    /// The scroll came to rest: start the rest timer.
    public mutating func scrollRested() {
        isScrolling = false
        restGeneration += 1
    }

    /// The rest timer ran out. Ignored if anything restarted it meanwhile (`generation` is not the
    /// current one) or if a scroll is under way.
    @discardableResult
    public mutating func restElapsed(generation: Int) -> Bool {
        guard generation == restGeneration, !isScrolling, isAwake else { return false }
        isAwake = false
        return true
    }

    /// The rule, without state: strictly more than one screen. A value that is not a number (a
    /// scroll view that has not reported yet) reads as the end, so the button cannot appear on a
    /// pre-layout frame.
    public static func decide(distance: CGFloat, screen: CGFloat, following: Bool) -> Bool {
        guard !following else { return false }
        guard distance.isFinite else { return false }
        return distance > max(screen, 1)
    }

    /// The button was tapped: it leaves the screen at once, on touch-down, instead of fading out
    /// under the finger while the glide runs.
    public mutating func returnedToEnd() {
        isShowing = false
        isAwake = false
    }

    /// Find opened: the transcript is showing a search result, not the reader's own position, so
    /// the button is hidden until the next decision.
    public mutating func reset() {
        isShowing = false
        isAwake = false
    }
}
