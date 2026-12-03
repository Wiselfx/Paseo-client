#if canImport(UIKit)
import AVFoundation
import Foundation
import Testing

@testable import PaseoUI

/// A mono 44.1 kHz WAV holding a 220 Hz tone for the given duration. The waveform reader
/// takes the file URL, so a real file (not a buffer) is the honest input.
private func writeToneWAV(seconds: Double) throws -> URL {
    let sampleRate = 44_100.0
    let frames = AVAudioFrameCount(max(1, Int(sampleRate * seconds)))
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    if let channel = buffer.floatChannelData?[0] {
        let step = 2 * Float.pi * 220 / Float(sampleRate)
        for index in 0..<Int(frames) {
            channel[index] = 0.4 * sin(step * Float(index))
        }
    }
    let url = FileManager.default.temporaryDirectory
        .appending(path: "paseo-waveform-\(UUID().uuidString).wav")
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    return url
}

@Test(arguments: [0.5, 1.0, 10.0])
func waveformBucketsHandleShortAndLongClips(seconds: Double) throws {
    let url = try writeToneWAV(seconds: seconds)
    defer { try? FileManager.default.removeItem(at: url) }

    // Short clips produce fewer than `audioBarCount` RMS chunks; the proportional mapping
    // must still return one bar per slot, in bounds, instead of trapping on a reversed range.
    let bars = AudioRow.waveformBuckets(fileURL: url)
    #expect(bars.count == Metrics.audioBarCount)
    #expect(bars.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    // A tone is audible across the whole clip: at least one bar sits above the flat floor.
    #expect(bars.contains { $0 > 0.06 })
}

@Test func waveformBucketsMissingFileIsFlat() {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "paseo-missing-\(UUID().uuidString).wav")
    let bars = AudioRow.waveformBuckets(fileURL: url)
    #expect(bars.count == Metrics.audioBarCount)
    #expect(bars.allSatisfy { $0 == 0.05 })
}
#endif
