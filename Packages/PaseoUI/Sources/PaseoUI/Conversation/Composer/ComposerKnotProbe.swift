#if canImport(UIKit)
import Foundation
import Synchronization

/// Inert measurement hook for the composer-knot simulator harness. In production `sink` is nil,
/// so `emit` evaluates nothing. The Canvas calls it with the frame's timestamp.
enum ComposerKnotProbe {
    private static let box = Mutex<(@Sendable (TimeInterval) -> Void)?>(nil)

    static var sink: (@Sendable (TimeInterval) -> Void)? {
        get { box.withLock { $0 } }
        set { box.withLock { $0 = newValue } }
    }

    @inline(__always)
    static func emit(at time: TimeInterval) {
        guard box.withLock({ $0 != nil }) else { return }
        let sink = box.withLock { $0 }
        sink?(time)
    }
}
#endif
