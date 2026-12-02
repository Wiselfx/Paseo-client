#if canImport(UIKit)
import AVFoundation
import Foundation
import OSLog
import PaseoStore

/// A continuous capture converter: one `AVAudioConverter` per input format, kept across
/// buffers so the sample-rate converter's phase survives the whole recording.
///
/// The one-shot `VoiceFormatConverter` signals `.endOfStream` after the single buffer it is
/// handed. That is correct for an independent playback chunk, but a capture stream asks the
/// converter for input again on every buffer, and an ended converter produces zero frames
/// forever. Here the input block reports `.haveData` once per call and `.noDataNow` after that;
/// `.endOfStream` is sent only by `finish()`, which drains the resampler's tail and resets.
///
/// Not thread-safe: the capture pipeline confines one instance to its serial queue.
final class StreamingPCMConverter {
    /// Output frames added to the exact ratio so the rate converter can emit carried-over frames
    /// without `convert` reporting a full output buffer and asking for input again.
    private static let frameSlack: Int = 64

    private let outputFormat: AVAudioFormat?
    private var converters: [String: AVAudioConverter] = [:]
    /// The input format of the last converted buffer: only that converter is still in the audio
    /// graph, so only it can hold carried-over frames.
    private var activeKey: String?
    /// Counters for the capture stats; reset by `reset()`.
    private(set) var resetCount = 0
    private(set) var errorCount = 0
    private var hasLoggedFailure = false

    init(outputFormat: AVAudioFormat?) {
        self.outputFormat = outputFormat
    }

    /// Converts one capture buffer. Never signals end of stream: later calls continue the same
    /// converter, preserving its phase. A nil result means this buffer produced no PCM; the
    /// caller reports it loudly instead of treating silence as normal.
    func convert(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard input.frameLength > 0, let outputFormat else { return nil }
        let key = Self.key(input.format)
        activeKey = key
        let converter: AVAudioConverter
        if let cached = converters[key] {
            converter = cached
        } else {
            guard let created = AVAudioConverter(from: input.format, to: outputFormat) else {
                recordFailure(reason: "cannot create converter \(key)")
                return nil
            }
            if converters.count > 8 { converters.removeAll() }
            converters[key] = created
            converter = created
        }
        let ratio = outputFormat.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(
            (Double(input.frameLength) * ratio).rounded(.up)) + AVAudioFrameCount(Self.frameSlack)
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity)
        else { return nil }

        var handedOff = false
        let status = converter.convert(
            to: output, error: nil,
            withInputFrom: { _, outStatus in
                guard !handedOff else {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                handedOff = true
                outStatus.pointee = .haveData
                return input
            })

        switch status {
        case .haveData, .inputRanDry:
            break
        case .endOfStream, .error:
            recordFailure(reason: "convert status \(status.rawValue)")
            converter.reset()
            resetCount += 1
            // A final partial buffer is still valid audio: return it before the reset.
            return output.frameLength > 0 ? output : nil
        @unknown default:
            recordFailure(reason: "unknown convert status \(status.rawValue)")
            converter.reset()
            resetCount += 1
            return output.frameLength > 0 ? output : nil
        }
        guard output.frameLength > 0 else { return nil }
        return output
    }

    /// Drains the rate converter's carried-over frames when capture stops: one pull that ends the
    /// stream, then a reset so the next capture session starts clean.
    func finish() -> AVAudioPCMBuffer? {
        defer { reset() }
        guard let outputFormat, let activeKey, let converter = converters[activeKey] else {
            return nil
        }
        let capacity = AVAudioFrameCount(
            max(1.0, (outputFormat.sampleRate * 0.25).rounded(.up)))
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity)
        else { return nil }
        let status = converter.convert(
            to: output, error: nil,
            withInputFrom: { _, outStatus in
                outStatus.pointee = .endOfStream
                return nil
            })
        if status == .error {
            recordFailure(reason: "finish status error")
        }
        guard output.frameLength > 0 else { return nil }
        return output
    }

    /// Drops every cached converter. Called at every capture start and on an input-format change.
    func reset() {
        converters.removeAll()
        activeKey = nil
    }

    private func recordFailure(reason: String) {
        errorCount += 1
        guard !hasLoggedFailure else { return }
        hasLoggedFailure = true
        VoiceLog.log.error("capture: converter \(reason, privacy: .public)")
    }

    private static func key(_ format: AVAudioFormat) -> String {
        "\(format.sampleRate)|\(format.channelCount)|\(format.commonFormat.rawValue)"
            + "|\(format.isInterleaved)"
    }
}
#endif
