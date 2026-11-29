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

    static func action(for phase: VoiceModeSession.Phase) -> VoicePhaseCapture {
        switch phase {
        case .listening:
            return .start
        default:
            return .stop
        }
    }
}
#endif
