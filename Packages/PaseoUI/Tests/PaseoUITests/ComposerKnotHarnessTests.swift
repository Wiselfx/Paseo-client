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
        let frames = [1.50, 2.10, 2.50, 2.90, 3.30, 3.56, 3.86, 5.00]
        var images = 0
        for (kindName, kind, slot) in [
            ("voice", ComposerKnotKind.voice, 273.0),
            ("dictation", ComposerKnotKind.dictation, 173.0),
        ] {
            let session = ComposerKnotSession(kind: kind)
            session.begin(at: 0)
            session.markReady(at: kind == .voice ? 2.0 : 0.0)
            let level = LiveWaveformBuffer()
            let assistant = LiveWaveformBuffer()
            for dark in [true, false] {
                for time in frames {
                    let view = HarnessKnotScreen(
                        session: session, level: level, assistant: assistant,
                        slotWidth: slot, dark: dark, timeOverride: time)
                        .frame(width: slot + 104, height: 76)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 3
                    guard let image = renderer.uiImage,
                        let data = image.pngData()
                    else {
                        throw HarnessError(description: "ImageRenderer produced no image")
                    }
                    let name = String(
                        format: "%@-%@-t%.2f.png", kindName, dark ? "dark" : "light", time)
                    try data.write(
                        to: URL(fileURLWithPath: outDirectory).appendingPathComponent(name))
                    images += 1
                }
            }
        }
        measurements.append(Measurement(
            scenario: "renders", metric: "fixed-time PNGs written", value: "\(images)",
            note: "voice 273 pt and dictation 173 pt, dark and light, 8 times each at 3×"))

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
        session.begin(at: now - 1.2)
        session.markReady(at: now - 1.2)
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
