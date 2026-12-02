#if canImport(UIKit)
import AVFoundation
import Foundation
import OSLog
import PaseoStore

/// Capture DSP that must not run on the main actor: copies each tap buffer, computes the
/// level, and converts to the 16 kHz int16 mono PCM the daemon expects. One serial queue,
/// one streaming converter per input format.
final class VoiceCapturePipeline: @unchecked Sendable {
    static let uploadSampleRate = 16_000.0
    /// Upstream's `discardFirstInputMillis` (`expo-two-way-audio/ios/AudioEngine.swift:30`):
    /// the mic's first two seconds after the first playback chunk are dropped, level included,
    /// because AEC has not adapted yet and the mic would otherwise hear the reply. Armed only by
    /// the first reply chunk, never by capture start.
    static let warmupDiscardSeconds = 2.0

    /// Session counters for the diagnostics Voice check and the once-a-second capture log. A
    /// snapshot is taken with `statsSnapshot()`, which drains the capture queue.
    struct Stats: Sendable, Equatable {
        var inputSampleRate: Double = 0
        var inputChannels: Int = 0
        var inputInterleaved = false
        var buffers = 0
        var inputFrames = 0
        var outputFrames = 0
        var emptyConversions = 0
        var converterResets = 0
        var converterErrors = 0
        var discardedSeconds = 0.0
        var peakDBFS = -120.0
        var rmsDBFS = -120.0
        var deliveredChunks = 0
        var deliveredBytes = 0
    }

    private let queue = DispatchQueue(label: "paseo.voice.capture", qos: .userInitiated)
    private let onChunk: @Sendable (Double, Data) -> Void
    private let converter: StreamingPCMConverter
    private let meter: AudioLevelMeter
    private let coalescer = VoiceUploadCoalescer()
    /// Injectable so tests can run a whole capture session in simulated time. Read on the
    /// capture queue only.
    private let clock: @Sendable () -> TimeInterval

    // Queue-confined delivery state. The engine's tap size is a hint, so a device may hand us
    // 1024-frame buffers (≈ 47 per second): coalesce them to one delivery per 33 ms instead of
    // hopping to the main actor per buffer.
    private var frameCount = 0
    private var lastLevelLog: TimeInterval = 0
    private var lastNoPCMLog: TimeInterval = 0
    /// Carried onto the PCM flushed at stop, whose level is otherwise no longer computed.
    private var lastEasedLevel: Double = 0
    /// AEC warm-up: samples arriving before this instant are dropped, and the window is armed
    /// at most once per capture session (`resetWarmupWindow` clears both on each start).
    private var discardUntil: TimeInterval = 0
    /// Input frames dropped inside the current window (report only).
    private var discardedInputFrames = 0
    /// The next delivered chunk is the first after a warm-up window ended.
    private var deliveryAfterWarmup = false

    // Session stats, reset by `resetWarmupWindow()`.
    private var stats = Stats()
    private var inputKey = ""
    private var sumSquares = 0.0
    private var sampleCount = 0

    /// `onChunk` receives the eased level and the PCM from the capture queue, in capture order.
    init(
        meter: AudioLevelMeter,
        now: @escaping @Sendable () -> TimeInterval = { Date.now.timeIntervalSince1970 },
        onChunk: @escaping @Sendable (Double, Data) -> Void
    ) {
        self.meter = meter
        self.clock = now
        self.onChunk = onChunk
        let uploadFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: VoiceCapturePipeline.uploadSampleRate,
            channels: 1, interleaved: true)
        self.converter = StreamingPCMConverter(outputFormat: uploadFormat)
    }

    /// A new capture session starts with a clean resampler and empty counters: a converter left
    /// mid-stream from the last lane would otherwise swallow this lane's first buffers.
    func resetWarmupWindow() {
        queue.async { [weak self] in
            guard let self else { return }
            self.discardUntil = 0
            self.discardedInputFrames = 0
            self.deliveryAfterWarmup = false
            self.coalescer.reset()
            self.frameCount = 0
            self.lastLevelLog = 0
            self.lastNoPCMLog = 0
            self.inputKey = ""
            self.stats = Stats()
            self.sumSquares = 0
            self.sampleCount = 0
            self.converter.reset()
            VoiceProbe.emit(.warmupReset(at: self.clock()))
        }
    }

    /// Arms the AEC warm-up window: mic input is dropped until `deadline`. Called from the main
    /// actor on the first reply chunk (upstream `playPCMData`), applied on the capture queue
    /// before the next delivery. Capture start never arms it.
    ///
    /// A reply that arrives while a window is still running extends it to its later deadline
    /// instead of stacking a second one; after a window has ended, the next arm starts fresh.
    func discardInput(until deadline: TimeInterval, source: String = "input") {
        queue.async { [weak self] in
            guard let self else { return }
            let now = self.clock()
            let wasActive = self.discardUntil > now
            self.discardUntil = max(self.discardUntil, deadline)
            if !wasActive {
                self.discardedInputFrames = 0
                // Anything already accumulated is inside the window too.
                self.coalescer.reset()
            }
            VoiceProbe.emit(.warmupArmed(
                source: source, seconds: max(0, self.discardUntil - now), at: now))
        }
    }

    /// Flushes the converter's carried-over tail and the coalescer's undelivered PCM, and waits
    /// for the serial queue to drain, so the last interval of a recording reaches `onChunk`
    /// before capture is torn down. Synchronous by design: call it only after the tap is removed
    /// and the engine stopped, and never from the capture queue.
    func flushPending() {
        queue.sync { [weak self] in
            guard let self else { return }
            if let tail = self.converter.finish(), let pcm = Self.pcm(from: tail) {
                self.stats.outputFrames += Int(tail.frameLength)
                // The coalescer may consider a frame due now; that chunk must not be dropped.
                if let immediate = self.coalescer.append(pcm, at: self.clock()),
                    !immediate.isEmpty
                {
                    self.recordDelivery(immediate)
                    self.onChunk(self.lastEasedLevel, immediate)
                }
            }
            let pcm = self.coalescer.flush()
            guard !pcm.isEmpty else { return }
            self.recordDelivery(pcm)
            self.onChunk(self.lastEasedLevel, pcm)
        }
    }

    /// Waits for every queued buffer to be processed. A test seam: production never needs it
    /// because the coalescer's cadence comes from the audio clock.
    func waitUntilIdle() {
        queue.sync {}
    }

    /// A snapshot of this capture session's counters. `queue.sync` also guarantees every buffer
    /// handed to `capture` so far is included.
    func statsSnapshot() -> Stats {
        queue.sync {
            var snapshot = stats
            snapshot.converterResets = converter.resetCount
            snapshot.converterErrors = converter.errorCount
            return snapshot
        }
    }

    /// Called on the audio thread. The engine reuses `buffer` as soon as this returns, so
    /// the samples are copied here; everything else runs on the serial queue.
    func capture(_ buffer: AVAudioPCMBuffer) {
        guard let frame = Frame(buffer) else { return }
        queue.async { [weak self] in
            guard let self, let result = self.process(frame) else { return }
            self.accumulate(result)
        }
    }

    /// Maps the level into the ring every buffer, and hands the PCM to the main actor at most 30
    /// times a second. Outside the AEC warm-up window nothing is dropped.
    private func accumulate(
        _ result: (level: Double, pcm: Data, inputFrames: Int, inputSeconds: Double)
    ) {
        let now = clock()
        // The AEC warm-up window: upstream skips the whole tap body, so neither the level nor
        // the PCM leaves the device. One timestamp compare per buffer, no timer.
        if discardUntil > 0 {
            guard now >= discardUntil else {
                discardedInputFrames += result.inputFrames
                stats.discardedSeconds += result.inputSeconds
                return
            }
            discardUntil = 0
            deliveryAfterWarmup = true
            VoiceLog.log.info("capture: AEC warm-up window ended")
            VoiceProbe.emit(.warmupEnded(
                droppedFrames: discardedInputFrames, at: now))
            discardedInputFrames = 0
        }
        // The bars read this ring from their own display link: the level never hops to the main
        // actor per buffer, and no SwiftUI view is invalidated by one (H1 §3).
        let eased = Double(meter.push(rms: Float(result.level), at: now))
        lastEasedLevel = eased
        logLevel(rms: result.level, eased: eased, at: now)
        guard let pcm = coalescer.append(result.pcm, at: now) else { return }
        if deliveryAfterWarmup {
            deliveryAfterWarmup = false
            VoiceProbe.emit(.captureChunkDelivered(at: now, afterWarmup: true))
        }
        frameCount += 1
        if pcm.isEmpty {
            warnIfNoPCM(at: now)
        } else {
            recordDelivery(pcm)
        }
        if frameCount == 1 {
            let suffix = pcm.isEmpty ? " (no PCM)" : ""
            VoiceLog.log.info("capture: first frame sent (\(pcm.count) bytes)\(suffix)")
        } else if frameCount % 50 == 0 {
            VoiceLog.log.debug("capture: \(self.frameCount) frames sent")
        }
        onChunk(eased, pcm)
    }

    private func recordDelivery(_ pcm: Data) {
        stats.deliveredChunks += 1
        stats.deliveredBytes += pcm.count
    }

    /// A converter that keeps returning zero frames is the failure this rescue exists for: say it
    /// once a second at error level, with the numbers needed to tell it from real silence.
    private func warnIfNoPCM(at now: TimeInterval) {
        guard now - lastNoPCMLog >= 1 else { return }
        lastNoPCMLog = now
        VoiceLog.log.error(
            "capture: converter produced no PCM (\(self.stats.buffers) buffers, \(self.stats.inputFrames) input frames, \(self.stats.emptyConversions) empty conversions, \(self.converter.resetCount) resets, \(self.converter.errorCount) errors)")
    }

    /// Once a second, at debug: the raw RMS in dB and the eased 0…1 level. This is the line the
    /// next device run is read from when the bars still look wrong.
    private func logLevel(rms: Double, eased: Double, at now: TimeInterval) {
        guard now - lastLevelLog >= 1 else { return }
        lastLevelLog = now
        let db = 20 * log10(max(rms, 1e-5))
        VoiceLog.log.debug(
            "level db=\(db.formatted(.number.precision(.fractionLength(1))), privacy: .public) eased=\(eased.formatted(.number.precision(.fractionLength(3))), privacy: .public)")
    }

    private func process(_ frame: Frame) -> (level: Double, pcm: Data, inputFrames: Int, inputSeconds: Double)? {
        guard let inputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: frame.sampleRate,
            channels: AVAudioChannelCount(frame.channels.count), interleaved: false),
            let source = AVAudioPCMBuffer(
                pcmFormat: inputFormat, frameCapacity: frame.frameLength),
            let destination = source.floatChannelData
        else { return nil }
        source.frameLength = frame.frameLength
        for (index, channel) in frame.channels.enumerated() {
            channel.withUnsafeBufferPointer { samples in
                guard let base = samples.baseAddress else { return }
                destination[index].update(from: base, count: Int(frame.frameLength))
            }
        }
        let key = "\(frame.sampleRate)|\(frame.channels.count)"
        if key != inputKey {
            inputKey = key
            // A route change invalidates the old resampler's input format. A fresh converter
            // starts this buffer, not one buffer later.
            converter.reset()
        }
        let level = Self.level(frame.channels.first ?? [])
        updateLevelStats(frame)
        stats.buffers += 1
        stats.inputFrames += Int(frame.frameLength)
        stats.inputSampleRate = frame.sampleRate
        stats.inputChannels = frame.channels.count
        stats.inputInterleaved = false
        guard let converted = converter.convert(source),
            let pcm = Self.pcm(from: converted)
        else {
            stats.emptyConversions += 1
            return (level, Data(), Int(frame.frameLength), seconds(frame))
        }
        stats.outputFrames += Int(converted.frameLength)
        return (level, pcm, Int(frame.frameLength), seconds(frame))
    }

    private func updateLevelStats(_ frame: Frame) {
        for channel in frame.channels {
            var sum = 0.0
            var peak = 0.0
            for sample in channel {
                let value = Double(sample)
                sum += value * value
                let magnitude = abs(value)
                if magnitude > peak { peak = magnitude }
            }
            sumSquares += sum
            sampleCount += channel.count
            let peakDB = 20 * log10(max(peak, 1e-7))
            if peakDB > stats.peakDBFS { stats.peakDBFS = peakDB }
        }
        let rms = sampleCount > 0 ? (sumSquares / Double(sampleCount)).squareRoot() : 0
        stats.rmsDBFS = 20 * log10(max(rms, 1e-7))
    }

    private func seconds(_ frame: Frame) -> Double {
        frame.sampleRate > 0 ? Double(frame.frameLength) / frame.sampleRate : 0
    }

    /// `int16ChannelData` is an array of channel pointers; the samples live behind the first one.
    private static func pcm(from buffer: AVAudioPCMBuffer) -> Data? {
        guard buffer.frameLength > 0, let channel = buffer.int16ChannelData?[0] else { return nil }
        return Data(bytes: channel, count: Int(buffer.frameLength) * 2)
    }

    private static func level(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        return Double((sum / Float(samples.count)).squareRoot())
    }

    /// Copy of one tap buffer, detached from the engine's storage.
    private struct Frame: Sendable {
        var sampleRate: Double
        var frameLength: AVAudioFrameCount
        var channels: [[Float]]

        init?(_ buffer: AVAudioPCMBuffer) {
            let length = Int(buffer.frameLength)
            let channelCount = Int(buffer.format.channelCount)
            // The input node delivers deinterleaved float32; `floatChannelData[i]` for an
            // interleaved buffer would be one pointer into the whole thing, so bail out.
            guard length > 0, channelCount > 0, !buffer.format.isInterleaved,
                let data = buffer.floatChannelData
            else { return nil }
            var channels: [[Float]] = []
            channels.reserveCapacity(channelCount)
            for index in 0..<channelCount {
                channels.append(Array(UnsafeBufferPointer(start: data[index], count: length)))
            }
            self.sampleRate = buffer.format.sampleRate
            self.frameLength = buffer.frameLength
            self.channels = channels
        }
    }
}
#endif
