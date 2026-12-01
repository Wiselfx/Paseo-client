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
}
#endif
