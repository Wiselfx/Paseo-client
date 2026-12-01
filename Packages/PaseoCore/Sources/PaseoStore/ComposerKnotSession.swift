import Foundation

/// The event log behind the composer knot: when the entrance began, when the mic became ready,
/// when the stop was requested and when mute changed. The view derives every frame from these
/// stamps, so a recycled composer cannot replay an entrance and backgrounding cannot leave the
/// animation catching up. Owned by `VoiceModeSession` / `DictationController`, never `@State`.
@MainActor
public final class ComposerKnotSession {
    public let kind: ComposerKnotKind
    /// Seconds since 1970 (the audio engine's level clock).
    public private(set) var startedAt: TimeInterval?
    public private(set) var readyAt: TimeInterval?
    public private(set) var exitAt: TimeInterval?
    public private(set) var mutedAt: TimeInterval?
    public private(set) var isMuted = false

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

    /// How long the exit layer still has to draw, clamped to zero.
    public func exitRemaining(at now: TimeInterval = Date.now.timeIntervalSince1970) -> TimeInterval {
        guard let exitAt else { return 0 }
        return max(0, exitAt + KnotTimeline.exitDuration(exitT: exitAt, kind: kind) - now)
    }

    public func isExiting(at now: TimeInterval = Date.now.timeIntervalSince1970) -> Bool {
        guard let exitAt else { return false }
        return now < exitAt + KnotTimeline.exitDuration(exitT: exitAt, kind: kind)
    }

    /// The piano-like phase name VoiceOver reads. Only phase changes produce a new value.
    public func accessibilityPhase(
        at now: TimeInterval, speaking: Bool, assistantSpeaking: Bool
    ) -> String {
        guard isExiting(at: now) else {
            if isMuted { return "Muted" }
            if assistantSpeaking { return "Assistant speaking" }
            if speaking { return "You're speaking" }
            return readyAt == nil ? "Connecting" : "Listening"
        }
        return "Voice mode off"
    }
}
