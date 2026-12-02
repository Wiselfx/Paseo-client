#if canImport(UIKit)
/// When the AEC discard window may be armed. Upstream arms it only from `playPCMData`, on the
/// first assistant chunk of a capture session (`hasFirstInputBeenDiscarded`); capture start
/// never discards. Pure, so the harness can pin the rule without an engine.
enum VoiceWarmupPolicy {
    enum Trigger: String, Sendable {
        case captureStart
        case firstReplyChunk
    }

    static func shouldArm(on trigger: Trigger) -> Bool {
        switch trigger {
        case .captureStart:
            return false
        case .firstReplyChunk:
            return true
        }
    }
}
#endif
