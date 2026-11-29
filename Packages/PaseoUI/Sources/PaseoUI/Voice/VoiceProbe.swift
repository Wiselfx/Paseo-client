#if canImport(UIKit)
import Foundation
import Synchronization

/// Measurement hooks for the voice/dictation startup harness
/// (`VoiceStartupHarnessTests`). Everything here is inert in production: `sink` is nil,
/// so `emit` evaluates nothing and starts no task.
///
/// Events carry their own `at` (seconds since 1970) because the capture pipeline emits
/// from its own queue, not the main actor. The sink itself is called on the emitting
/// thread, so a recorder must be thread safe.
enum VoiceProbe {
    enum Event: Sendable {
        // Dictation. The controller's clock and stop paths.
        case dictationToggle(starting: Bool, at: TimeInterval)
        case dictationLive(at: TimeInterval)
        case dictationHeard(at: TimeInterval)
        case dictationTick(seconds: Double, at: TimeInterval)
        case dictationStop(reason: String, at: TimeInterval)

        // Real-time voice capture.
        case captureStart(at: TimeInterval)
        case captureLive(at: TimeInterval)
        case captureStop(at: TimeInterval)
        case warmupArmed(source: String, seconds: Double, at: TimeInterval)
        case warmupReset(at: TimeInterval)
        case warmupEnded(droppedFrames: Int, at: TimeInterval)
        case captureChunkDelivered(at: TimeInterval, afterWarmup: Bool)

        // The wiring's phase decision (ComposerVoiceWiring).
        case phase(name: String, at: TimeInterval)
    }

    private static let box = Mutex<(sink: (@Sendable (Event) -> Void)?, enabled: Bool)>(
        (nil, false))

    static var sink: (@Sendable (Event) -> Void)? {
        get { box.withLock { $0.sink } }
        set {
            box.withLock { state in
                state.sink = newValue
                state.enabled = newValue != nil
            }
        }
    }

    /// The autoclosure keeps `Date.now` and the event allocation out of production.
    @inline(__always)
    static func emit(_ event: @autoclosure () -> Event) {
        guard box.withLock({ $0.enabled }) else { return }
        let value = event()
        let sink = box.withLock { $0.sink }
        sink?(value)
    }
}
#endif
