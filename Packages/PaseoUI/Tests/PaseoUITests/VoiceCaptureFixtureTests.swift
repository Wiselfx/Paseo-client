import AVFoundation
import Foundation
import PaseoStore
import SwiftUI
import XCTest

@testable import PaseoUI

/// A clock the pipeline reads on its capture queue; the test advances it in simulated time.
private final class VoiceTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval

    init(_ value: TimeInterval = 0) { self.value = value }

    func now() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ time: TimeInterval) {
        lock.lock()
        value = time
        lock.unlock()
    }
}

private final class VoiceTestDeliveryLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(at: TimeInterval, pcm: Data)] = []

    func append(at time: TimeInterval, pcm: Data) {
        lock.lock()
        entries.append((time, pcm))
        lock.unlock()
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    var all: [(at: TimeInterval, pcm: Data)] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

/// Device-free proof that the real `VoiceCapturePipeline` turns a 48 kHz microphone stream into
/// the 16 kHz int16 PCM the daemon transcribes, across buffer sizes and input rates, with no
/// silent converter and no gap. It also pins the AEC warm-up rule: capture start discards
/// nothing, and the first reply chunk discards exactly its window.
///
/// The simulator has no microphone, so this drives the pipeline directly with buffers from
/// `fixture-48k-float.raw`; a tap would only add a format read.
@MainActor
final class VoiceCaptureFixtureTests: XCTestCase {
    private static let uploadRate = 16_000.0
    private static let fixtureSamples = 61_486

    // MARK: Harness

    private struct CaptureRun {
        var samples: [Int16]
        var deliveryTimes: [TimeInterval]
        var stats: VoiceCapturePipeline.Stats
        var pcm: Data
    }

    private struct Measurement {
        var scenario: String
        var metric: String
        var value: String
        var note: String
    }

    // MARK: Tests

    func testCaptureConvertsEveryRouteWithoutLosingAudio() throws {
        let fixture = try Self.voiceFixture()
        let float48 = try Self.float48Fixture()
        let clock = VoiceTestClock()
        let log = VoiceTestDeliveryLog()
        let meter = AudioLevelMeter(band: .voiceChat, buffer: LiveWaveformBuffer())
        let pipeline = VoiceCapturePipeline(
            meter: meter,
            now: { clock.now() },
            onChunk: { _, pcm in
                guard !pcm.isEmpty else { return }
                log.append(at: clock.now(), pcm: pcm)
            })

        var measurements: [Measurement] = []
        var primaryPCM = Data()

        let runs: [(name: String, samples: [Float], rate: Double, chunk: Int)] = [
            ("48 kHz / 4800-frame buffers", float48, 48_000, 4_800),
            ("48 kHz / 4096-frame buffers", float48, 48_000, 4_096),
            ("48 kHz / 1024-frame buffers", float48, 48_000, 1_024),
            ("44.1 kHz / 4410-frame buffers", try Self.resample(float48, from: 48_000, to: 44_100), 44_100, 4_410),
            ("24 kHz / 2400-frame buffers", try Self.resample(float48, from: 48_000, to: 24_000), 24_000, 2_400),
            ("16 kHz / 1600-frame control", try Self.float16Control(fixture), 16_000, 1_600),
        ]

        for (index, run) in runs.enumerated() {
            clock.set(0)
            log.clear()
            pipeline.resetWarmupWindow()
            pipeline.waitUntilIdle()

            let result = try capture(
                pipeline: pipeline, clock: clock, log: log,
                samples: run.samples, rate: run.rate, chunkFrames: run.chunk,
                discard: nil)

            XCTAssertEqual(
                Double(result.samples.count), Double(Self.fixtureSamples),
                accuracy: Double(Self.fixtureSamples) * 0.005,
                "\(run.name): delivered sample count")
            XCTAssertGreaterThan(result.samples.map { abs(Int($0)) }.max() ?? 0, 3_000,
                                 "\(run.name): peak")
            XCTAssertLessThanOrEqual(maxGap(result.deliveryTimes), 0.101,
                                     "\(run.name): delivery gap")
            XCTAssertEqual(result.stats.emptyConversions, 0, "\(run.name): empty conversions")
            let rmsDelta = abs(Self.dB(Self.rms(result.samples)) - Self.dB(Self.rms(fixture)))
            XCTAssertLessThanOrEqual(rmsDelta, 1.5, "\(run.name): RMS within 1.5 dB")
            let correlation = Self.bestCorrelation(
                result.samples.map { Double($0) }, fixture.map { Double($0) }, maxLag: 64)
            XCTAssertGreaterThanOrEqual(correlation.value, 0.9,
                                        "\(run.name): correlation at lag \(correlation.lag)")
            if index == 0 { primaryPCM = result.pcm }

            measurements.append(Measurement(
                scenario: run.name, metric: "samples / peak / RMS dB / xcorr / empty",
                value: "\(result.samples.count) / \(result.samples.map { abs(Int($0)) }.max() ?? 0) / "
                    + String(format: "%.2f", Self.dB(Self.rms(result.samples))) + " / "
                    + String(format: "%.3f", correlation.value) + " / \(result.stats.emptyConversions)",
                note: String(format: "max delivery gap %.0f ms", maxGap(result.deliveryTimes) * 1000)))
        }

        // The lane-2 bug: one pipeline, two capture sessions back to back.
        clock.set(0)
        log.clear()
        pipeline.resetWarmupWindow()
        pipeline.waitUntilIdle()
        let second = try capture(
            pipeline: pipeline, clock: clock, log: log,
            samples: float48, rate: 48_000, chunkFrames: 4_800, discard: nil)
        XCTAssertEqual(
            Double(second.samples.count), Double(Self.fixtureSamples),
            accuracy: Double(Self.fixtureSamples) * 0.005, "second capture on the same pipeline")
        XCTAssertEqual(second.stats.emptyConversions, 0, "second capture: empty conversions")

        XCTAssertEqual(
            Double(primaryPCM.count / 2), Double(Self.fixtureSamples),
            accuracy: Double(Self.fixtureSamples) * 0.005)

        // The moderator's cross-check against the real daemon: our real conversion, written out.
        try writeArtifacts(pcm: primaryPCM, measurements: measurements)
    }

    func testVoiceWarmupOnlyDropsTheReplyWindow() throws {
        let float48 = try Self.float48Fixture()
        let fixture = try Self.voiceFixture()
        let clock = VoiceTestClock()
        let log = VoiceTestDeliveryLog()
        let meter = AudioLevelMeter(band: .voiceChat, buffer: LiveWaveformBuffer())
        let pipeline = VoiceCapturePipeline(
            meter: meter,
            now: { clock.now() },
            onChunk: { _, pcm in
                guard !pcm.isEmpty else { return }
                log.append(at: clock.now(), pcm: pcm)
            })

        // No discard: the first delivery is immediate and nothing is lost.
        clock.set(0)
        pipeline.resetWarmupWindow()
        pipeline.waitUntilIdle()
        let live = try capture(
            pipeline: pipeline, clock: clock, log: log,
            samples: float48, rate: 48_000, chunkFrames: 4_800, discard: nil)
        XCTAssertLessThanOrEqual(live.deliveryTimes.first ?? .infinity, 0.101,
                                 "capture start must not hold audio")
        XCTAssertEqual(Double(live.samples.count), Double(Self.fixtureSamples),
                       accuracy: Double(Self.fixtureSamples) * 0.005)
        XCTAssertEqual(live.stats.discardedSeconds, 0, "capture start discards nothing")

        // Reply window armed at 1.0 s for 2.0 s: exactly that speech is missing.
        clock.set(0)
        log.clear()
        pipeline.resetWarmupWindow()
        pipeline.waitUntilIdle()
        let armed = try capture(
            pipeline: pipeline, clock: clock, log: log,
            samples: float48, rate: 48_000, chunkFrames: 4_800,
            discard: (armAt: 1.0, until: 3.0))
        let expected = Self.fixtureSamples - 32_000
        XCTAssertEqual(Double(armed.samples.count), Double(expected), accuracy: 1_600,
                       "reply window removes 2.0 s")
        // The drop is decided per input buffer, so the output boundary can drift from the
        // exact 1.0 s/3.0 s sample bounds by the resampler's per-call output-count jitter
        // (tens of samples after twenty 100 ms buffers). Check each surviving run against its
        // own segment and allow the boundary drift in the lag search.
        let firstRun = Self.bestCorrelation(
            armed.samples.prefix(16_000).map { Double($0) },
            fixture.prefix(16_000).map { Double($0) }, maxLag: 256)
        XCTAssertGreaterThanOrEqual(
            firstRun.value, 0.9,
            "speech before the reply window survives (lag \(firstRun.lag))")
        let secondRun = Self.bestCorrelation(
            armed.samples.dropFirst(16_000).map { Double($0) },
            fixture.dropFirst(48_000).map { Double($0) }, maxLag: 256)
        XCTAssertGreaterThanOrEqual(
            secondRun.value, 0.9,
            "speech after the reply window survives (lag \(secondRun.lag))")
        XCTAssertGreaterThan(armed.stats.discardedSeconds, 1.9)
        XCTAssertLessThan(armed.stats.discardedSeconds, 2.1)
        print("reply-window correlations: before=\(firstRun) after=\(secondRun) "
            + "samples=\(armed.samples.count)")
        writeDebugPCM(armed.pcm, name: "capture-reply-window.pcm")

        // Dictation never arms a discard: nothing is missing (covered by `live` above).
    }

    func testStreamingConverterYieldsFramesForEveryBuffer() throws {
        guard let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1,
                interleaved: true)
        else {
            XCTFail("audio formats unavailable")
            return
        }
        let converter = StreamingPCMConverter(outputFormat: outputFormat)
        var total = 0
        for _ in 0..<30 {
            let buffer = try XCTUnwrap(Self.floatBuffer([Float](repeating: 0.1, count: 1_600),
                                                        rate: 48_000))
            let output = try XCTUnwrap(converter.convert(buffer), "every buffer must convert")
            XCTAssertGreaterThan(output.frameLength, 0)
            total += Int(output.frameLength)
        }
        XCTAssertEqual(Double(total), 16_000, accuracy: 320)

        // Negative control: the old one-shot mode ends after the first buffer.
        let oneShot = VoiceFormatConverter()
        let first = try XCTUnwrap(Self.floatBuffer([Float](repeating: 0.1, count: 1_600),
                                                   rate: 48_000))
        let second = try XCTUnwrap(Self.floatBuffer([Float](repeating: 0.1, count: 1_600),
                                                    rate: 48_000))
        let firstOutput = try XCTUnwrap(oneShot.convert(first, to: outputFormat, reset: false))
        XCTAssertGreaterThan(firstOutput.frameLength, 0)
        let secondOutput = oneShot.convert(second, to: outputFormat, reset: false)
        XCTAssertEqual(
            secondOutput?.frameLength ?? 0, 0,
            "the old one-shot converter yields one buffer and then nothing")
    }

    func testSceneAndWarmupPolicies() {
        XCTAssertEqual(ScenePhaseAudioPolicy.action(for: .inactive), .keep)
        XCTAssertEqual(ScenePhaseAudioPolicy.action(for: .background), .stop)
        XCTAssertEqual(ScenePhaseAudioPolicy.action(for: .active), .keep)
        XCTAssertFalse(VoiceWarmupPolicy.shouldArm(on: .captureStart))
        XCTAssertTrue(VoiceWarmupPolicy.shouldArm(on: .firstReplyChunk))
        XCTAssertEqual(VoicePhaseCapture.action(for: .stopping).rawValue, "stop")
        XCTAssertEqual(VoicePhaseCapture.action(for: .listening).rawValue, "start")
        XCTAssertEqual(VoicePhaseCapture.action(for: .waiting).rawValue, "keep")
        XCTAssertEqual(VoicePhaseCapture.action(for: .playing).rawValue, "keep")
    }

    // MARK: Capture driver

    private func capture(
        pipeline: VoiceCapturePipeline, clock: VoiceTestClock, log: VoiceTestDeliveryLog,
        samples: [Float], rate: Double, chunkFrames: Int,
        discard: (armAt: Double, until: Double)?
    ) throws -> CaptureRun {
        var frameIndex = 0
        var armed = false
        while frameIndex < samples.count {
            let time = Double(frameIndex) / rate
            if let discard, !armed, time >= discard.armAt - 1e-9 {
                clock.set(discard.armAt)
                pipeline.discardInput(until: discard.until, source: "reply")
                pipeline.waitUntilIdle()
                armed = true
            }
            clock.set(time)
            let count = min(chunkFrames, samples.count - frameIndex)
            let buffer = try XCTUnwrap(
                Self.floatBuffer(Array(samples[frameIndex..<frameIndex + count]), rate: rate))
            pipeline.capture(buffer)
            pipeline.waitUntilIdle()
            frameIndex += count
        }
        pipeline.flushPending()
        let entries = log.all
        var pcm = Data()
        for entry in entries { pcm.append(entry.pcm) }
        return CaptureRun(
            samples: Self.int16Samples(pcm),
            deliveryTimes: entries.map(\.at),
            stats: pipeline.statsSnapshot(),
            pcm: pcm)
    }

    private func maxGap(_ times: [TimeInterval]) -> TimeInterval {
        guard times.count > 1 else { return 0 }
        var gap: TimeInterval = 0
        for index in 1..<times.count {
            gap = max(gap, times[index] - times[index - 1])
        }
        return gap
    }

    // MARK: Measurements

    private static func rms(_ samples: [Int16]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum = 0.0
        for sample in samples { sum += Double(sample) * Double(sample) }
        return (sum / Double(samples.count)).squareRoot()
    }

    private static func dB(_ value: Double) -> Double {
        20 * log10(max(value, 1e-7))
    }

    /// Best normalised cross-correlation of `a` against `b` within ±`maxLag` samples.
    private static func bestCorrelation(
        _ a: [Double], _ b: [Double], maxLag: Int
    ) -> (lag: Int, value: Double) {
        var best = (lag: 0, value: -Double.infinity)
        for lag in -maxLag...maxLag {
            var dot = 0.0
            var aa = 0.0
            var bb = 0.0
            for index in 0..<a.count {
                let other = index - lag
                guard other >= 0, other < b.count else { continue }
                dot += a[index] * b[other]
                aa += a[index] * a[index]
                bb += b[other] * b[other]
            }
            guard aa > 0, bb > 0 else { continue }
            let value = dot / (aa.squareRoot() * bb.squareRoot())
            if value > best.value { best = (lag, value) }
        }
        return best
    }

    // MARK: Fixtures and buffers

    private static func voiceFixture() throws -> [Int16] {
        let data = try resource("fixture", extension: "pcm", subdirectory: "voice")
        return int16Samples(data)
    }

    private static func float48Fixture() throws -> [Float] {
        let data = try resource(
            "fixture-48k-float", extension: "raw", subdirectory: "voice")
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Float] in
            let count = data.count / 4
            var samples = [Float]()
            samples.reserveCapacity(count)
            for index in 0..<count {
                let bits = UInt32(littleEndian: raw.loadUnaligned(
                    fromByteOffset: index * 4, as: UInt32.self))
                samples.append(Float(bitPattern: bits))
            }
            return samples
        }
    }

    private static func float16Control(_ fixture: [Int16]) throws -> [Float] {
        fixture.map { Float($0) / 32_768 }
    }

    private static func int16Samples(_ data: Data) -> [Int16] {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Int16] in
            let count = data.count / 2
            var samples = [Int16]()
            samples.reserveCapacity(count)
            for index in 0..<count {
                let bits = UInt16(littleEndian: raw.loadUnaligned(
                    fromByteOffset: index * 2, as: UInt16.self))
                samples.append(Int16(bitPattern: bits))
            }
            return samples
        }
    }

    private static func floatBuffer(_ samples: [Float], rate: Double) -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1,
            interleaved: false),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, samples.count))),
            let channel = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            channel.update(from: base, count: samples.count)
        }
        return buffer
    }

    /// One-shot resample for the 44.1/24 kHz runs. The pipeline under test then converts that
    /// route to 16 kHz exactly as it would a real device at that rate.
    private static func resample(_ samples: [Float], from: Double, to: Double) throws -> [Float] {
        let input = try XCTUnwrap(floatBuffer(samples, rate: from))
        let inputFormat = input.format
        guard let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: to, channels: 1,
                interleaved: false),
            let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        else { throw XCTSkip("resampler unavailable") }
        let capacity = AVAudioFrameCount(
            (Double(samples.count) * to / from).rounded(.up)) + 64
        let output = try XCTUnwrap(
            AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity))
        var handed = false
        let status = converter.convert(
            to: output, error: nil,
            withInputFrom: { _, outStatus in
                guard !handed else {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                handed = true
                outStatus.pointee = .haveData
                return input
            })
        guard status != .error, let channel = output.floatChannelData?[0] else {
            throw XCTSkip("test-side resampling failed")
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }

    private static func resource(
        _ name: String, extension ext: String, subdirectory: String
    ) throws -> Data {
        // SwiftPM may keep the copied directory's last component or the whole relative path.
        let candidates: [String?] = [subdirectory, "Fixtures/" + subdirectory, nil]
        let url = try XCTUnwrap(
            candidates.lazy.compactMap {
                Bundle.module.url(forResource: name, withExtension: ext, subdirectory: $0)
            }.first,
            "\(name).\(ext) is missing from the test bundle")
        return try Data(contentsOf: url)
    }

    // MARK: Report

    /// The armed run's delivered bytes, for diagnosing a boundary failure from the artifact.
    private func writeDebugPCM(_ pcm: Data, name: String) {
        let directory = ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["HARNESS_OUT"]
        guard let directory else { return }
        try? pcm.write(
            to: URL(fileURLWithPath: (directory as NSString).appendingPathComponent(name)))
    }

    private func writeArtifacts(pcm: Data, measurements: [Measurement]) throws {
        let directory = ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("voice-capture-harness")
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true)
        try pcm.write(
            to: URL(fileURLWithPath: (directory as NSString)
                .appendingPathComponent("capture-48k-to-16k.pcm")))

        var markdown = "# Voice capture fixture report\n\n"
        markdown += "| scenario | metric | value | note |\n| --- | --- | --- | --- |\n"
        for measurement in measurements {
            markdown += "| \(measurement.scenario) | \(measurement.metric) | "
                + "\(measurement.value) | \(measurement.note) |\n"
        }
        try markdown.write(
            toFile: (directory as NSString).appendingPathComponent("report-voice-capture.md"),
            atomically: true, encoding: .utf8)
        let root: [String: Any] = [
            "measurements": measurements.map {
                ["scenario": $0.scenario, "metric": $0.metric, "value": $0.value,
                 "note": $0.note]
            },
        ]
        let json = try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try json.write(
            to: URL(fileURLWithPath: (directory as NSString)
                .appendingPathComponent("report-voice-capture.json")))
        print(markdown)
    }
}
