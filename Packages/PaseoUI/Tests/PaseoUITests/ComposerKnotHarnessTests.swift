#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// Measurement, not a pass/fail test. Renders the production `ComposerKnot` at fixed times in
/// dark and light (PNGs into `TRANSCRIPT_HARNESS_OUT`) and runs the live animation for 2.5 s
/// through `ComposerKnotProbe`, writing draw intervals and hitches to `report.md`/`report.json`.
/// It fails only when the harness itself cannot run.
@MainActor
final class ComposerKnotHarnessTests: XCTestCase {
    private struct Measurement {
        var scenario: String
        var metric: String
        var value: String
        var note: String
    }

    func testComposerKnotFramesAndPacing() async throws {
        let outDirectory =
            ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("knot-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        var measurements: [Measurement] = []
        let writeFrames = [0.20, 0.50, 0.80, 1.00]
        let midWriteExitFrames = [0.62, 0.70, 0.85, 1.00, 1.10]
        let voiceFrames = [1.50, 2.10, 2.50, 2.90, 3.30, 3.56, 3.86, 5.00]
        let dictationFrames = [1.50, 2.10, 2.50, 2.90, 3.30, 3.86]
        let exitFrames = [9.60, 9.90, 10.10, 10.30, 10.55]
        let interruptFrames = [2.55, 2.70, 2.90, 3.10, 3.40]
        let dictationExitFrames = [4.40, 4.60, 4.80, 5.00, 5.30]
        let reduceFrames = [0.40, 1.00, 2.50, 3.50, 4.20]
        let reduceExitFrames = [9.60, 9.70, 9.90, 10.10]
        let scenarios: [(name: String, kind: ComposerKnotKind, slot: Double,
                         ready: Double, exitAt: Double?, times: [Double], reduce: Bool)] = [
            ("voice-write", .voice, 273, 2.0, nil, writeFrames, false),
            ("voice-midwrite-exit", .voice, 273, 2.0, 0.62, midWriteExitFrames, false),
            ("voice", .voice, 273, 2.0, nil, voiceFrames, false),
            ("dictation", .dictation, 173, 0.0, nil, dictationFrames, false),
            ("voice-exit", .voice, 273, 2.0, 9.60, exitFrames, false),
            ("voice-interrupt", .voice, 273, 2.0, 2.55, interruptFrames, false),
            ("dictation-exit", .dictation, 173, 0.0, 4.40, dictationExitFrames, false),
            ("voice-reduce", .voice, 273, 2.0, nil, reduceFrames, true),
            ("voice-reduce-exit", .voice, 273, 2.0, 9.60, reduceExitFrames, true),
        ]
        var images = 0
        for scenario in scenarios {
            for dark in [true, false] {
                let session = ComposerKnotSession(kind: scenario.kind)
                session.begin(at: 0)
                session.markReady(at: scenario.ready)
                if let exitAt = scenario.exitAt { session.beginExit(at: exitAt) }
                let level = LiveWaveformBuffer()
                let assistant = LiveWaveformBuffer()
                var lastLevelTime = -1.0
                // The reference clips start speaking at 4.2 s (voice) and ~2.4 s (dictation);
                // feed that level so the live/exit curls are comparable, but leave the 3.86 s
                // voice hand-off silent like the reference frame.
                let levelStart = scenario.kind == .voice ? 4.20 : 2.40
                let levelValue: Float = scenario.kind == .voice ? 0.55 : 0.30
                for time in scenario.times {
                    if time >= levelStart, time > lastLevelTime {
                        var sample = max(time - 0.35, lastLevelTime)
                        while sample <= time {
                            level.push(levelValue, at: sample)
                            assistant.push(0.15, at: sample)
                            sample += 1.0 / 29.0
                        }
                        lastLevelTime = time
                    }
                    let view = HarnessKnotScreen(
                        session: session, level: level, assistant: assistant,
                        slotWidth: scenario.slot, dark: dark,
                        reduceMotion: scenario.reduce, timeOverride: time)
                        .frame(width: scenario.slot + 104, height: 76)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 3
                    guard let image = renderer.uiImage,
                        let data = image.pngData()
                    else {
                        throw HarnessError(description: "ImageRenderer produced no image")
                    }
                    let name = String(
                        format: "%@-%@-t%.2f.png", scenario.name,
                        dark ? "dark" : "light", time)
                    try data.write(
                        to: URL(fileURLWithPath: outDirectory).appendingPathComponent(name))
                    images += 1
                }
            }
        }
        measurements.append(Measurement(
            scenario: "renders", metric: "fixed-time PNGs written", value: "\(images)",
            note: "write, mid-write exit, intro, live exit, mid-pull interrupt and Reduce Motion, dark and light, at 3×"))

        let pacing = try await measurePacing()
        measurements += pacing

        let note = """
            Simulator \(UIDevice.current.model) iOS \(UIDevice.current.systemVersion). The real \
            ComposerKnot/TimelineView/Canvas runs in a hosted window; draw instants come from \
            ComposerKnotProbe. Fixed-time images use ImageRenderer with an injected clock. A \
            device run at 120 Hz is still the authority for ProMotion pacing.
            """
        let markdown = Self.markdown(note: note, measurements: measurements)
        try markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report.md"),
            atomically: true, encoding: .utf8)
        let json = try JSONSerialization.data(
            withJSONObject: measurements.map {
                ["scenario": $0.scenario, "metric": $0.metric, "value": $0.value, "note": $0.note]
            },
            options: [.prettyPrinted, .sortedKeys])
        try json.write(
            to: URL(fileURLWithPath: (outDirectory as NSString).appendingPathComponent(
                "report.json")))
        print(markdown)
        let attachment = XCTAttachment(string: markdown)
        attachment.name = "report.md"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func measurePacing() async throws -> [Measurement] {
        let session = ComposerKnotSession(kind: .voice)
        let now = Date.now.timeIntervalSince1970
        // Live, not intro: epoch stamps five seconds back put the renderer in the breathing
        // string, the state the pacing number exists to measure.
        session.begin(at: now - 5.0)
        session.markReady(at: now - 5.0)
        let level = LiveWaveformBuffer()
        let assistant = LiveWaveformBuffer(capacity: 32)
        let screen = HarnessKnotScreen(
            session: session, level: level, assistant: assistant, slotWidth: 273,
            dark: true, timeOverride: nil)
        let host = UIHostingController(rootView: screen)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first
        {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        window.layoutIfNeeded()

        // Let the window, hosting controller and first TimelineView frames settle; the metric
        // below is steady-state animation pacing, not window installation. The one-off
        // installation gap would otherwise read as a hitch.
        try await Task.sleep(for: .milliseconds(250))
        KnotProbeSamples.shared.reset()
        ComposerKnotProbe.sink = { time in
            KnotProbeSamples.shared.append(time)
        }
        defer { ComposerKnotProbe.sink = nil }

        let end = Date.now.addingTimeInterval(2.5)
        var phase = 0.0
        while Date.now < end {
            phase += 1.0 / 30
            let user = Float(0.35 + 0.30 * sin(phase * 1.7))
            let reply = Float(0.20 + 0.15 * sin(phase * 0.9))
            level.push(user, at: Date.now.timeIntervalSince1970)
            assistant.push(reply, at: Date.now.timeIntervalSince1970)
            try await Task.sleep(for: .milliseconds(33))
        }
        let times = KnotProbeSamples.shared.snapshot()
        let intervals = zip(times.dropFirst(), times).map { $0 - $1 }.filter { $0 > 0 }
        let sorted = intervals.sorted()
        let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let worst = sorted.last ?? 0
        let hitches = intervals.count { $0 > max(median * 2, 0.025) }
        let seconds = (times.last ?? 0) - (times.first ?? 0)
        return [
            Measurement(
                scenario: "pacing", metric: "draws", value: "\(times.count)",
                note: "Canvas draws over 2.5 s, injected mic/assistant levels at 30 Hz"),
            Measurement(
                scenario: "pacing", metric: "median interval",
                value: String(format: "%.2f ms", median * 1000),
                note: "probe timestamp deltas; simulator cadence, not ProMotion"),
            Measurement(
                scenario: "pacing", metric: "p95 interval",
                value: String(format: "%.2f ms", p95 * 1000), note: "sorted intervals"),
            Measurement(
                scenario: "pacing", metric: "worst interval",
                value: String(format: "%.2f ms", worst * 1000), note: "single worst gap"),
            Measurement(
                scenario: "pacing", metric: "hitches (>2× median or >25 ms)",
                value: "\(hitches)", note: "\(String(format: "%.2f", seconds)) s observed"),
        ]
    }

    private static func markdown(note: String, measurements: [Measurement]) -> String {
        var text = "# Letting Go composer-knot harness\n\n\(note)\n\n"
        text += "| scenario | metric | value | note |\n|---|---|---|---|\n"
        for measurement in measurements {
            text += "| \(measurement.scenario) | \(measurement.metric) | \(measurement.value)"
                + " | \(measurement.note) |\n"
        }
        return text
    }

    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }


}
#endif
