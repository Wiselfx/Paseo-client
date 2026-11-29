#if canImport(UIKit)
import AVFoundation

/// Carries an input node across to the cooperative pool for a voice-processing switch.
/// `AVAudioInputNode` is not `Sendable`, but the caller only starts that switch on a stopped
/// engine and touches nothing else on the graph until it returns (see
/// `VoiceAudioEngine.enableVoiceProcessingOffMain` and
/// `DictationController.enableVoiceProcessing`). A top-level type, so it does not inherit the
/// main-actor isolation of its callers.
struct VoiceInputNodeBox: @unchecked Sendable {
    let node: AVAudioInputNode
}
#endif
