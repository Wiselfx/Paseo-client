import Foundation
import Observation

/// The event log behind the composer knot: when the entrance began, when the mic became ready,
/// when the stop was requested and when mute changed. The view derives every frame from these
/// stamps, so a recycled composer cannot replay an entrance and backgrounding cannot leave the
/// animation catching up. Owned by `VoiceModeSession` / `DictationController`, never `@State`.
///
/// `@Observable` so the composer's VoiceOver value tracks readiness: `markReady` does not change
/// any property of the owning session, and a plain class would leave the element announcing
/// "Connecting" after the mic was ready.
@MainActor @Observable
public final class ComposerKnotSession {
    public let kind: ComposerKnotKind
    /// Seconds since 1970 (the audio engine's level clock).
    public private(set) var startedAt: TimeInterval?
    public private(set) var readyAt: TimeInterval?
    public private(set) var exitAt: TimeInterval?
    public private(set) var mutedAt: TimeInterval?
    public private(set) var isMuted = false
    /// The laid-out slot line length, reported by the composer view. The motion clocks are timed
    /// for `KnotTimeline.referenceLineLength`; a wider slot scales them so peak point speed stays
    /// inside the 2 pt per frame budget (see `KnotTimeline.motionScale`).
    public private(set) var lineLength = KnotTimeline.referenceLineLength

    public init(kind: ComposerKnotKind) {
        self.kind = kind
    }

    /// Starts (or restarts) the entrance. Called once per tap, from the store.
    public func begin(at now: TimeInterval = Date.now.timeIntervalSince1970) {
        startedAt = now
        readyAt = nil
        exitAt = nil
        mutedAt = nil
        isMuted = false
    }

    /// The mic is ready to drive the live string. For voice this is the end of the startup AEC
    /// window; for dictation it is the moment recording went live.
    public func markReady(at now: TimeInterval = Date.now.timeIntervalSince1970) {
        guard let startedAt, exitAt == nil else { return }
        readyAt = max(now, startedAt)
    }

    /// The user stopped, cancelled or sent: the action has already run. The exit is visual only.
    public func beginExit(at now: TimeInterval = Date.now.timeIntervalSince1970) {
        guard startedAt != nil, exitAt == nil else { return }
        exitAt = now
    }

    public func setMuted(_ muted: Bool, at now: TimeInterval = Date.now.timeIntervalSince1970) {
        guard isMuted != muted else { return }
        isMuted = muted
        mutedAt = now
    }

    public func reset() {
        startedAt = nil
        readyAt = nil
        exitAt = nil
        mutedAt = nil
        isMuted = false
    }

    /// The layout reports the slot's line length once (and on any resize). Not animation state,
    /// so `reset()` keeps it.
    public func setLineLength(_ length: Double) {
        guard length > 0, abs(length - lineLength) > 0.01 else { return }
        lineLength = length
    }

    /// `KnotTimeline` is in design seconds for the reference slot; wider slots need proportionally
    /// more real time for the same point speed.
    public var motionScale: Double {
        KnotTimeline.motionScale(lineLength: lineLength)
    }

    /// The exit duration in real seconds. `exitAt` is an epoch stamp, so the design-phase
    /// progress is measured from `startedAt`; the result is then scaled to the laid-out slot.
    private func exitDuration(at exitAt: TimeInterval) -> TimeInterval {
        let designExit = (exitAt - (startedAt ?? exitAt)) / motionScale
        return KnotTimeline.exitDuration(exitT: designExit, kind: kind) * motionScale
    }

    /// How long the exit layer still has to draw, clamped to zero.
    public func exitRemaining(at now: TimeInterval = Date.now.timeIntervalSince1970) -> TimeInterval {
        guard let exitAt else { return 0 }
        return max(0, exitAt + exitDuration(at: exitAt) - now)
    }

    public func isExiting(at now: TimeInterval = Date.now.timeIntervalSince1970) -> Bool {
        guard let exitAt else { return false }
        return now < exitAt + exitDuration(at: exitAt)
    }
}
