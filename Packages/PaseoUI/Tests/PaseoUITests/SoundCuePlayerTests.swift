#if canImport(UIKit)
import AVFoundation
import Testing
@testable import PaseoUI

@MainActor
struct SoundCuePlayerTests {
    /// Both voices render a mono float buffer. Allocation failure returns nil instead of trapping,
    /// so a cue that cannot be built is simply skipped.
    @Test func cuesRenderBuffers() {
        #expect(SoundCuePlayer.buffer(for: .completion) != nil)
        #expect(SoundCuePlayer.buffer(for: .permission) != nil)
    }

    /// Every voice has decayed well before the end of the buffer; the tail must be zeroed rather
    /// than playing whatever the allocation held (the pre-fix noisy-tail bug).
    @Test func cueTailIsSilent() throws {
        for kind in [SoundCueKind.completion, SoundCueKind.permission] {
            let buffer = try #require(SoundCuePlayer.buffer(for: kind))
            let samples = try #require(buffer.floatChannelData?[0])
            let frames = Int(buffer.frameLength)
            let tailStart = frames - Int(0.1 * 44_100)
            #expect(tailStart > 0)
            let tail = UnsafeBufferPointer(start: samples.advanced(by: tailStart), count: frames - tailStart)
            #expect(tail.allSatisfy { $0 == 0 })
        }
    }
}
#endif
