#if canImport(UIKit)
import Foundation
import PaseoStore

/// The immutable clock the Canvas draws from: a snapshot of the session's event log plus the
/// frame time. Passing this across the TimelineView closure keeps the drawing a pure function
/// and avoids touching the main-actor session inside the renderer.
struct KnotClock: Sendable {
    var kind: ComposerKnotKind
    var startedAt: Double?
    var readyAt: Double?
    var exitAt: Double?
    var mutedAt: Double?
    var isMuted: Bool
    var now: Double

    var elapsed: Double? {
        guard let startedAt else { return nil }
        return now - startedAt
    }

    /// The readiness stamp on the same elapsed basis as `elapsed`. The session stores epoch
    /// stamps (it shares the audio engine's clock); the timeline is elapsed-based.
    var readyElapsed: Double? {
        guard let startedAt, let readyAt else { return nil }
        return readyAt - startedAt
    }

    /// The exit stamp on the elapsed basis.
    var exitElapsed: Double? {
        guard let startedAt, let exitAt else { return nil }
        return exitAt - startedAt
    }
}
#endif
