#if canImport(UIKit)
import AVFoundation
import Foundation
import XCTest

@testable import PaseoUI

/// The waveform bar mapping must survive a clip shorter than its 48 bars. The reader takes
/// the file URL, so a real file (not a buffer) is the honest input.
final class AudioWaveformTests: XCTestCase {
    /// A mono 44.1 kHz WAV holding a 220 Hz tone for the given duration.
    private func writeToneWAV(seconds: Double) throws -> URL {
        let sampleRate = 44_100.0
        let frames = AVAudioFrameCount(max(1, Int(sampleRate * seconds)))
        let bufferFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: bufferFormat, frameCapacity: frames)!
        buffer.frameLength = frames
        if let channel = buffer.floatChannelData?[0] {
            let step = 2 * Float.pi * 220 / Float(sampleRate)
            for index in 0..<Int(frames) {
                channel[index] = 0.4 * sin(step * Float(index))
            }
        }
        let url = FileManager.default.temporaryDirectory
            .appending(path: "paseo-waveform-\(UUID().uuidString).wav")
        // A 16-bit WAV is universally readable; AVAudioFile converts the float buffer on write.
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
        return url
    }

    func testShortAndLongClipsProduceInBoundsBars() throws {
        // Clips under ~4 s yield fewer than 48 RMS chunks; the old fixed stride built a range
        // whose lower bound passed its upper one and trapped on the tap. Every duration here
        // must instead map cleanly across all 48 bars.
        for seconds in [0.5, 1.0, 10.0] {
            let url = try writeToneWAV(seconds: seconds)
            defer { try? FileManager.default.removeItem(at: url) }

            let bars = AudioRow.waveformBuckets(fileURL: url)
            XCTAssertEqual(bars.count, Metrics.audioBarCount)
            XCTAssertTrue(bars.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
            XCTAssertTrue(
                bars.contains { $0 > 0.06 }, "a \(seconds) s tone should have visible bars")
        }
    }

    func testMissingFileIsFlat() {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "paseo-missing-\(UUID().uuidString).wav")
        let bars = AudioRow.waveformBuckets(fileURL: url)
        XCTAssertEqual(bars, Array(repeating: 0.05, count: Metrics.audioBarCount))
    }
}
#endif
