#if canImport(UIKit)
import PaseoStore

/// What `ComposerVoiceWiring` does with capture when the lane changes phase.
///
/// Extracted from the modifier so the voice harness can read the policy without hosting
/// the composer or starting a microphone. The wiring itself is the only caller.
enum VoicePhaseCapture: String, Sendable {
    case start
    case stop
    case keep

    /// Capture is started once, when the lane reaches `.listening`, and stays live through
    /// `.waiting` and `.playing`: the daemon needs the mic for barge-in, and the AEC warm-up
    /// is armed inside that single capture session. Only the lane ending stops it.
    static func action(for phase: VoiceModeSession.Phase) -> VoicePhaseCapture {
        switch phase {
        case .listening:
            return .start
        case .waiting, .playing, .starting:
            return .keep
        case .stopping, .disabled:
            return .stop
        }
    }
}
#endif
