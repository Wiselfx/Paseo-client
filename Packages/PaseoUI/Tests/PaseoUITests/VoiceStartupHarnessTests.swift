import AVFoundation
import Foundation
import PaseoStore
import UIKit
import XCTest

@testable import PaseoUI

/// A measurement, not a pass/fail test: it times the two waits the voice warm-up change
/// touches and writes the numbers to `TRANSCRIPT_HARNESS_OUT` (`report.md`,
/// `report.json`) for the CI job to keep.
///
/// What a simulator can measure without a microphone or Speech authorization:
///
/// - Dictation's real listening clock and stop path, driven through the controller's inert
///   harness seam (`startHarnessListening` / `harnessHear`): how long after the last heard
///   word the controller stops itself.
/// - The wiring's capture policy per lane phase (`VoicePhaseCapture.action`): whether a
///   phase transition stops the mic.
/// - The real capture pipeline's AEC warm-up window (`VoiceCapturePipeline`), fed synthetic
///   16 kHz buffers: capture start discards nothing, how long mic input is dropped after a
///   reply PCM, and whether a later reply in the same capture session arms it again.
///
/// It does not start `AVAudioEngine` capture: a simulator test host has no microphone
/// usage description, so touching the input would abort the test host. Echo, AEC and
/// barge-in need a device run.
/// The probe sink runs on the capture queue as well as the main actor.
private final class VoiceProbeRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [VoiceProbe.Event] = []

    func record(_ event: VoiceProbe.Event) {
        lock.lock()
        events.append(event)
        lock.unlock()
    }

    func clear() {
        lock.lock()
        events.removeAll()
        lock.unlock()
    }

    func snapshot() -> [VoiceProbe.Event] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}

private final class VoiceDeliveryLog: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [(at: TimeInterval, bytes: Int)] = []

    func record(at: TimeInterval, bytes: Int) {
        lock.lock()
        samples.append((at, bytes))
        lock.unlock()
    }

    var all: [(at: TimeInterval, bytes: Int)] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }
}

@MainActor
final class VoiceStartupHarnessTests: XCTestCase {
    private struct Measurement {
        var scenario: String
        var metric: String
        var value: String
        var note: String
    }

    private struct ScenarioEvents {
        var scenario: String
        var start: TimeInterval
        var events: [(kind: String, at: TimeInterval)]
    }

    private static let feedFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)

    func testVoiceStartup() async throws {
        let outDirectory = ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("voice-startup-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        let recorder = VoiceProbeRecorder()
        VoiceProbe.sink = { event in recorder.record(event) }
        defer { VoiceProbe.sink = nil }

        var measurements: [Measurement] = []
        var scenarios: [ScenarioEvents] = []

        let dictation = await measureDictationWait(recorder: recorder)
        measurements += dictation.measurements
        scenarios.append(dictation.events)

        measurements += measurePhasePolicy()

        let warmup = await measureWarmup(recorder: recorder)
        measurements += warmup.measurements
        scenarios.append(warmup.events)

        let device = UIDevice.current
        let deviceNote =
            "Simulator \(device.model) iOS \(device.systemVersion). No microphone, no Speech "
            + "authorization, no AVAudioSession activation. Dictation drives the controller's real "
            + "clock and stop path through an inert harness seam. The AEC discard drives the real "
            + "VoiceCapturePipeline with synthetic 16 kHz buffers. Echo, AEC and barge-in need a "
            + "device run."

        let markdown = Self.markdown(
            deviceNote: deviceNote, measurements: measurements, scenarios: scenarios)
        let json = try Self.json(
            deviceNote: deviceNote, measurements: measurements, scenarios: scenarios)
        try markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report.md"),
            atomically: true, encoding: .utf8)
        try json.write(
            to: URL(fileURLWithPath: (outDirectory as NSString).appendingPathComponent("report.json")))

        print(markdown)
        let attachment = XCTAttachment(string: markdown)
        attachment.name = "report.md"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: Dictation

    private func measureDictationWait(
        recorder: VoiceProbeRecorder
    ) async -> (measurements: [Measurement], events: ScenarioEvents) {
        recorder.clear()
        let started = Date.now.timeIntervalSince1970
        let dictation = DictationController()
        dictation.startHarnessListening()
        try? await Task.sleep(for: .milliseconds(200))
        let heardAt = Date.now.timeIntervalSince1970
        dictation.harnessHear("hello world")

        // The auto-stop polls every 500 ms, so 2.5 s of silence lands at 2.5–3.0 s.
        let deadline = Date.now.addingTimeInterval(8)
        var stoppedAt: TimeInterval?
        while Date.now < deadline {
            if !dictation.isListening {
                stoppedAt = Date.now.timeIntervalSince1970
                break
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        let stopEvent = recorder.snapshot().first {
            if case .dictationStop = $0 { return true }
            return false
        }
        let stopEventAt = stopEvent.map(Self.eventTime)
        dictation.stop(keepingDraft: true)
        try? await Task.sleep(for: .milliseconds(120))

        var measurements: [Measurement] = []
        if let stopEventAt {
            measurements.append(Measurement(
                scenario: "dictation",
                metric: "last heard word -> auto-stop",
                value: String(format: "%.2f s", stopEventAt - heardAt),
                note: "probe stop event minus probe heard event; 500 ms poll gives 2.0–3.0 s"))
        } else if stoppedAt != nil {
            measurements.append(Measurement(
                scenario: "dictation",
                metric: "last heard word -> auto-stop",
                value: String(format: "%.2f s", (stoppedAt ?? heardAt) - heardAt),
                note: "isListening turned false without a stop event"))
        } else {
            measurements.append(Measurement(
                scenario: "dictation",
                metric: "last heard word -> auto-stop",
                value: "no stop in 8.0 s",
                note: "still listening; this branch has no silence auto-stop"))
        }

        let liveAt = recorder.snapshot().first {
            if case .dictationLive = $0 { return true }
            return false
        }.map(Self.eventTime)
        measurements.append(Measurement(
            scenario: "dictation",
            metric: "tap -> harness listening clock",
            value: String(format: "%.3f s", (liveAt ?? started) - started),
            note: "harness seam; the real permission/session/engine start is not measurable here"))

        return (
            measurements,
            ScenarioEvents(
                scenario: "dictation", start: started,
                events: recorder.snapshot().map { (Self.eventKind($0), Self.eventTime($0)) })
        )
    }

    // MARK: Phase policy

    private func measurePhasePolicy() -> [Measurement] {
        let phases: [VoiceModeSession.Phase] = [
            .disabled, .starting, .listening, .waiting, .playing, .stopping,
        ]
        let names = phases.map { String(describing: $0) }
        let actions = phases.map { VoicePhaseCapture.action(for: $0).rawValue }
        let pairs = Array(zip(names, actions))
        let table = pairs.map { "\($0.0)=\($0.1)" }.joined(separator: ", ")
        let stopping = pairs.filter { $0.1 == "stop" }.map { $0.0 }
        let harmful = pairs
            .filter { ($0.0 == "waiting" || $0.0 == "playing") && $0.1 == "stop" }
            .map { $0.0 }
        return [
            Measurement(
                scenario: "voice-phase", metric: "capture action per phase", value: table,
                note: "VoicePhaseCapture.action"),
            Measurement(
                scenario: "voice-phase", metric: "phases that stop capture",
                value: stopping.isEmpty ? "none" : stopping.joined(separator: ", "),
                note: "stopping and disabled are the lane ending; waiting/playing are the bug"),
            Measurement(
                scenario: "voice-phase", metric: "capture stopped during waiting/playing",
                value: harmful.isEmpty ? "no" : "yes",
                note: harmful.isEmpty
                    ? "mic stays live through the reply for barge-in"
                    : "mic is torn down for the whole reply; the user cannot barge in"),
        ]
    }

    // MARK: AEC warm-up

    private func measureWarmup(
        recorder: VoiceProbeRecorder
    ) async -> (measurements: [Measurement], events: ScenarioEvents) {
        recorder.clear()
        let started = Date.now.timeIntervalSince1970
        let meter = AudioLevelMeter(band: .voiceChat, buffer: LiveWaveformBuffer())
        let deliveries = VoiceDeliveryLog()
        let pipeline = VoiceCapturePipeline(meter: meter) { _, pcm in
            deliveries.record(at: Date.now.timeIntervalSince1970, bytes: pcm.count)
        }

        let t0 = Date.now.timeIntervalSince1970
        pipeline.discardInput(until: t0 + 2.0, source: "reply")
        var sameCaptureArm: TimeInterval?
        var restartArm: TimeInterval?
        var didSame = false
        var didRestart = false

        // 6 s of 16 kHz input at 16 ms: capture start has no window, the first reply arm
        // runs from t0, a later reply arm in the same capture (no reset), and a later reply
        // after a restart.
        // (armed at 3.4 s, so its window ends at 5.4 s; keep feeding past it).
        let end = t0 + 6.0
        while Date.now.timeIntervalSince1970 < end {
            let now = Date.now.timeIntervalSince1970
            if !didSame, now >= t0 + 2.6 {
                didSame = true
                sameCaptureArm = now
                // The engine's `hasArmedInputWarmup` is still true: no resetWarmupWindow.
                pipeline.discardInput(until: now + 2.0, source: "reply")
            }
            if !didRestart, now >= t0 + 3.4 {
                didRestart = true
                // What a capture stop/start in the old wiring did between every phase.
                pipeline.resetWarmupWindow()
                let arm = Date.now.timeIntervalSince1970
                restartArm = arm
                pipeline.discardInput(until: arm + 2.0, source: "reply")
            }
            if let buffer = Self.makeBuffer() { pipeline.capture(buffer) }
            try? await Task.sleep(for: .milliseconds(16))
        }
        try? await Task.sleep(for: .milliseconds(150))

        let samples = deliveries.all
        let arms = recorder.snapshot().compactMap { event -> TimeInterval? in
            if case .warmupArmed(_, _, let at) = event { return at }
            return nil
        }
        let ends = recorder.snapshot().compactMap { event -> Int? in
            if case .warmupEnded(let dropped, _) = event { return dropped }
            return nil
        }
        func firstDelivery(after time: TimeInterval) -> TimeInterval? {
            samples.first(where: { $0.at > time })?.at
        }

        var measurements: [Measurement] = []
        measurements.append(Measurement(
            scenario: "voice-warmup", metric: "bytes delivered",
            value: "\(samples.reduce(0) { $0 + $1.bytes }) bytes",
            note: "delivered bytes, not delivery count"))
        if let firstArm = arms.first, let first = firstDelivery(after: firstArm) {
            measurements.append(Measurement(
                scenario: "voice-warmup", metric: "first reply: mic dropped",
                value: String(format: "%.2f s", first - firstArm),
                note: "first delivered chunk after discardInput; echo-safety window kept"))
        } else {
            measurements.append(Measurement(
                scenario: "voice-warmup", metric: "first reply: mic dropped",
                value: "no window/no delivery",
                note: "the pipeline did not arm or deliver; harness problem"))
        }
        if let arm = sameCaptureArm, let next = firstDelivery(after: arm) {
            measurements.append(Measurement(
                scenario: "voice-warmup", metric: "later reply, same capture: mic dropped",
                value: String(format: "%.2f s", next - arm),
                note: "a second discardInput after the previous window ended arms a fresh reply window"))
        }
        if let arm = restartArm, let next = firstDelivery(after: arm) {
            measurements.append(Measurement(
                scenario: "voice-warmup", metric: "later reply after capture restart: mic dropped",
                value: String(format: "%.2f s", next - arm),
                note: "resetWarmupWindow clears the window; a reply after it arms a fresh 2 s hole"))
        }
        measurements.append(Measurement(
            scenario: "voice-warmup", metric: "warm-up windows armed", value: "\(arms.count)",
            note: "each arm after the previous window ended counts; windows never stack"))
        measurements.append(Measurement(
            scenario: "voice-warmup", metric: "input frames dropped in the windows",
            value: ends.map(String.init).joined(separator: ", "),
            note: "input frames dropped inside each window"))

        return (
            measurements,
            ScenarioEvents(
                scenario: "voice-warmup", start: started,
                events: recorder.snapshot().map { (Self.eventKind($0), Self.eventTime($0)) })
        )
    }

    // MARK: Buffers

    private static func makeBuffer() -> AVAudioPCMBuffer? {
        guard let format = feedFormat,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)
        else { return nil }
        buffer.frameLength = 512
        if let channel = buffer.floatChannelData?[0] {
            for index in 0..<512 { channel[index] = 0 }
        }
        return buffer
    }

    // MARK: Probe events

    private static func eventTime(_ event: VoiceProbe.Event) -> TimeInterval {
        switch event {
        case .dictationToggle(_, let at), .dictationLive(let at), .dictationHeard(let at),
            .dictationTick(_, let at), .dictationStop(_, let at):
            return at
        case .captureStart(let at), .captureLive(let at), .captureStop(let at),
            .warmupArmed(_, _, let at), .warmupReset(let at), .warmupEnded(_, let at),
            .captureChunkDelivered(let at, _), .phase(_, let at):
            return at
        }
    }

    private static func eventKind(_ event: VoiceProbe.Event) -> String {
        switch event {
        case .dictationToggle(let starting, _): return "dictation.toggle(starting: \(starting))"
        case .dictationLive: return "dictation.live"
        case .dictationHeard: return "dictation.heard"
        case .dictationTick(let seconds, _): return "dictation.tick(\(Int(seconds))s)"
        case .dictationStop(let reason, _): return "dictation.stop(\(reason))"
        case .captureStart: return "capture.start"
        case .captureLive: return "capture.live"
        case .captureStop: return "capture.stop"
        case .warmupArmed(let source, let seconds, _):
            return "warmup.armed(\(source), \(String(format: "%.2f", seconds))s)"
        case .warmupReset: return "warmup.reset"
        case .warmupEnded(let dropped, _): return "warmup.ended(dropped \(dropped))"
        case .captureChunkDelivered(_, let afterWarmup):
            return "capture.chunk(afterWarmup: \(afterWarmup))"
        case .phase(let name, _): return "phase.\(name)"
        }
    }

    // MARK: Report

    private static func markdown(
        deviceNote: String, measurements: [Measurement], scenarios: [ScenarioEvents]
    ) -> String {
        var out = "# Voice startup harness report\n\n\(deviceNote)\n\n"
        out += "## Measurements\n\n"
        out += "| scenario | metric | value | note |\n| --- | --- | --- | --- |\n"
        for measurement in measurements {
            out += "| \(measurement.scenario) | \(measurement.metric) | \(measurement.value) "
                + "| \(measurement.note) |\n"
        }
        out += "\n## Probe events (seconds since scenario start)\n"
        for scenario in scenarios {
            out += "\n### \(scenario.scenario)\n\n"
            for event in scenario.events {
                out += "- \(String(format: "%.3f", event.at - scenario.start)) \(event.kind)\n"
            }
        }
        return out + "\n"
    }

    private static func json(
        deviceNote: String, measurements: [Measurement], scenarios: [ScenarioEvents]
    ) throws -> Data {
        let root: [String: Any] = [
            "device": deviceNote,
            "measurements": measurements.map {
                ["scenario": $0.scenario, "metric": $0.metric, "value": $0.value, "note": $0.note]
            },
            "events": scenarios.map { scenario -> [String: Any] in
                [
                    "scenario": scenario.scenario,
                    "events": scenario.events.map {
                        ["kind": $0.kind, "seconds": $0.at - scenario.start]
                    },
                ]
            },
        ]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }
}
