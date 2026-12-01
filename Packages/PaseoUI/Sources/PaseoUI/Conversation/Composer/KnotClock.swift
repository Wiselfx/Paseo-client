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

    /// The times the timeline and geometry functions expect: elapsed seconds divided by the
    /// slot's motion scale, which is in design seconds for the reference 263 pt line. The
    /// renderer uses only this conversion, so epoch stamps can never leak into `pullProgress`
    /// or `liveProgress`.
    struct DesignTimes: Sendable {
        var now: Double
        var ready: Double?
        var exit: Double?
        var scale: Double
    }

    func designTimes(lineLength: Double) -> DesignTimes? {
        guard let elapsed else { return nil }
        let scale = KnotTimeline.motionScale(lineLength: lineLength)
        return DesignTimes(
            now: elapsed / scale,
            ready: readyElapsed.map { $0 / scale },
            exit: exitElapsed.map { $0 / scale },
            scale: scale)
    }
}
#endif
