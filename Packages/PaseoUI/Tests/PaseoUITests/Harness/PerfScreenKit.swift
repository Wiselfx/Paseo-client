import Foundation
import QuartzCore
import SwiftUI
import UIKit

@testable import PaseoUI

/// Shared plumbing for the baseline journeys: a phone-sized window that behaves like the app's
/// (connected scene when the test host has one), hierarchy lookups, waits, statistics and the
/// report writer. Nothing here changes app behaviour.
@MainActor
enum PerfHarness {
    static let screen = CGRect(x: 0, y: 0, width: 393, height: 852)

    // MARK: Hosting

    static func makeWindow<Content: View>(
        _ root: Content
    ) -> (window: UIWindow, controller: UIHostingController<Content>) {
        let controller = UIHostingController(rootView: root)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first
        {
            window = UIWindow(windowScene: scene)
            window.frame = screen
        } else {
            window = UIWindow(frame: screen)
        }
        window.traitOverrides.userInterfaceStyle = .dark
        window.traitOverrides[ThemeChoiceTrait.self] = .dark
        window.backgroundColor = UIColor(Palette.background)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        return (window, controller)
    }

    static func tearDown(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    static func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let found = view as? T { return found }
        for child in view.subviews {
            if let found = find(type, in: child) { return found }
        }
        return nil
    }

    static func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        var out: [T] = []
        if let found = view as? T { out.append(found) }
        for child in view.subviews { out += all(type, in: child) }
        return out
    }

    // MARK: Waiting

    static func waitUntil(
        timeout: Duration = .seconds(10), interval: Duration = .milliseconds(5),
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: interval)
        }
        return condition()
    }

    /// The first display-link tick after `startedAt`, in seconds, or nil when no frame arrives.
    static func firstFrame(_ probe: PerfFrameProbe, since startedAt: CFTimeInterval) async -> Double? {
        _ = await waitUntil(timeout: .seconds(5)) { probe.count > 0 }
        guard let first = probe.times.first else { return nil }
        return first - startedAt
    }

    static func waitForTranscript(
        in window: UIWindow, expectedItems: Int? = nil, timeout: Duration = .seconds(20)
    ) async -> (collectionView: TranscriptCollectionView, engine: TranscriptEngine)? {
        let found = await waitUntil(timeout: timeout) {
            guard let collectionView = find(TranscriptCollectionView.self, in: window) else {
                return false
            }
            guard let expected = expectedItems else { return true }
            return collectionView.engine?.items.count == expected
        }
        guard found,
            let collectionView = find(TranscriptCollectionView.self, in: window),
            let engine = collectionView.engine
        else { return nil }
        return (collectionView, engine)
    }

    /// Waits until the transcript's content size and item count have stopped changing for 300 ms.
    static func waitUntilSettled(
        _ collectionView: TranscriptCollectionView, engine: TranscriptEngine,
        timeout: Duration = .seconds(20)
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var lastSize = CGSize.zero
        var lastItems = -1
        var stableSince = clock.now
        while clock.now < deadline {
            let size = collectionView.contentSize
            let items = engine.items.count
            if size == lastSize && items == lastItems {
                if clock.now - stableSince > .milliseconds(300) { return items > 0 }
            } else {
                lastSize = size
                lastItems = items
                stableSince = clock.now
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return engine.items.count > 0
    }

    // MARK: Performance counters

    /// Body evaluations and counters recorded by the production `PaseoPerf` instrument since the
    /// previous drain. `PASEO_PERF_FORCE=1` turns the instrument on in the test process. Counters
    /// are prefixed `count.` so a body name and a counter name can never collide in the report.
    static func drainBodies() -> [String: Int] {
        let state = PaseoPerf.drain()
        var out = state.bodies
        for (key, value) in state.counts { out["count." + key] = value }
        for (key, stat) in state.spans {
            out["span." + key + ".n"] = stat.count
            out["span." + key + ".totalMs"] = Int((stat.total * 1000).rounded())
            out["span." + key + ".maxMs"] = Int((stat.max * 1000).rounded())
        }
        for mark in state.marks { out["mark." + mark, default: 0] += 1 }
        return out
    }

    static func topBodies(_ bodies: [String: Int], limit: Int = 12) -> [String: Int] {
        var out: [String: Int] = [:]
        for (key, value) in bodies.sorted(by: { $0.value > $1.value }).prefix(limit) {
            out[key] = value
        }
        return out
    }

    // MARK: Statistics

    static func mean(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]
    }

    static func median(_ values: [Double]) -> Double { percentile(values, 0.5) }

    static func coefficientOfVariation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let average = mean(values)
        guard average != 0 else { return 0 }
        let variance = values.map { ($0 - average) * ($0 - average) }.reduce(0, +)
            / Double(values.count - 1)
        return variance.squareRoot() / average
    }

    static func mb(_ bytes: UInt64) -> Double { PerfMemory.megabytes(bytes) }
}

// MARK: - Report

struct PerfJourneyReport {
    let name: String
    var notes: [String]
    var runs: [[String: Any]]
    /// The table's headline metric, e.g. "settled", in milliseconds.
    let latencyLabel: String
}

@MainActor
enum PerfReportWriter {
    private static func f(_ value: Double, _ digits: Int = 2) -> String {
        String(format: "%.\(digits)f", value)
    }

    private static func number(_ value: Any?) -> Double {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? Bool { return value ? 1 : 0 }
        return 0
    }

    static func write(
        _ journeys: [PerfJourneyReport], device: String, directory: String
    ) throws {
        var markdown = "# Paseo performance baseline\n\n\(device)\n\n"
        markdown +=
            "Every journey runs the production views in a phone-sized window; data is decoded by "
            + "the production response types. Frame pacing is a CADisplayLink on the main run loop "
            + "(budget = the display link's own); a hitch is an interval over 1.5 budgets. Memory is "
            + "`TASK_VM_INFO.phys_footprint`, sampled every 50 ms. Body counts come from the "
            + "production `PaseoPerf` counters, forced on in the test process only. "
            + "Simulator numbers are not device numbers; use them to rank and to compare revisions.\n\n"

        markdown += "## Summary\n\n"
        markdown += "| Journey | Latency | p50 frame | p95 frame | hitches | hitch time | peak MB |\n"
        markdown += "|---|---|---|---|---|---|---|\n"
        for journey in journeys {
            let runs = journey.runs
            let latencies = runs.map { number($0[journey.latencyLabel]) }
            let p50 = runs.map { number(($0["frames"] as? [String: Any])?["p50ms"]) }
            let p95 = runs.map { number(($0["frames"] as? [String: Any])?["p95ms"]) }
            let hitches = runs.map { number(($0["frames"] as? [String: Any])?["hitches"]) }
            let hitchRatio = runs.map {
                number(($0["frames"] as? [String: Any])?["hitchTimeRatio"])
            }
            let peak = runs.map { number($0["peakMB"]) }
            markdown +=
                "| \(journey.name) | \(f(PerfHarness.median(latencies))) ms (\(journey.latencyLabel)) | "
                + "\(f(PerfHarness.median(p50))) ms | \(f(PerfHarness.median(p95))) ms | "
                + "\(Int(PerfHarness.median(hitches))) | "
                + "\(f(PerfHarness.median(hitchRatio) * 100, 1))% | "
                + "\(f(PerfHarness.median(peak), 1)) |\n"
        }

        var noise: [(String, Double)] = []
        for journey in journeys {
            let latencies = journey.runs.map { number($0[journey.latencyLabel]) }
            noise.append((journey.name + " " + journey.latencyLabel,
                          PerfHarness.coefficientOfVariation(latencies)))
            let p95 = journey.runs.map { number(($0["frames"] as? [String: Any])?["p95ms"]) }
            noise.append((journey.name + " p95 frame",
                          PerfHarness.coefficientOfVariation(p95)))
        }

        for journey in journeys {
            markdown += "\n## \(journey.name)\n\n"
            if !journey.notes.isEmpty {
                markdown += "- " + journey.notes.joined(separator: "\n- ") + "\n\n"
            }
            markdown +=
                "| Run | \(journey.latencyLabel) | frames | p50 ms | p95 ms | p99 ms | hitches | dropped | hitch time | worst ms | peak MB |\n"
            markdown += "|---|---|---|---|---|---|---|---|---|---|---|\n"
            for (index, run) in journey.runs.enumerated() {
                let frames = run["frames"] as? [String: Any] ?? [:]
                markdown +=
                    "| \(index + 1) | \(f(run[journey.latencyLabel] as? Double ?? 0)) ms | "
                    + "\(frames["frames"] as? Int ?? 0) | \(f(frames["p50ms"] as? Double ?? 0)) | "
                    + "\(f(frames["p95ms"] as? Double ?? 0)) | \(f(frames["p99ms"] as? Double ?? 0)) | "
                    + "\(frames["hitches"] as? Int ?? 0) | \(frames["droppedFrames"] as? Int ?? 0) | "
                    + "\(f((frames["hitchTimeRatio"] as? Double ?? 0) * 100, 1))% | "
                    + "\(f(frames["worstMs"] as? Double ?? 0)) | "
                    + "\(f(run["peakMB"] as? Double ?? 0, 1)) |\n"
            }

            // Everything the journey measured beyond the fixed columns.
            let extraKeys = Set(journey.runs.flatMap { $0.keys }).subtracting([
                journey.latencyLabel, "frames", "peakMB", "bodies",
            ]).sorted()
            if !extraKeys.isEmpty {
                markdown += "\n| Run | " + extraKeys.joined(separator: " | ") + " |\n"
                markdown += "|---|" + String(repeating: "---|", count: extraKeys.count) + "\n"
                for (index, run) in journey.runs.enumerated() {
                    markdown += "| \(index + 1) | "
                    markdown += extraKeys.map { key in
                        if let value = run[key] as? Double { return f(value, 2) }
                        if let value = run[key] as? Int { return "\(value)" }
                        if let value = run[key] as? String { return value }
                        if let value = run[key] as? Bool { return value ? "yes" : "no" }
                        return ""
                    }.joined(separator: " | ")
                    markdown += " |\n"
                }
            }

            let bodies = journey.runs.compactMap { $0["bodies"] as? [String: Int] }
            if !bodies.isEmpty {
                let merged = bodies.reduce(into: [String: Int]()) { partial, next in
                    for (key, value) in next { partial[key, default: 0] += value }
                }
                markdown += "\nBody evaluations / counters (sum over runs): "
                markdown += merged.sorted { $0.value > $1.value }.prefix(14)
                    .map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
                markdown += "\n"
            }
        }

        let noisiest = noise.sorted { $0.1 > $1.1 }.prefix(5)
        markdown += "\n## Noisiest numbers\n\n"
        markdown +=
            "Coefficient of variation across the runs (stdev / mean). Anything above ~15% is a "
            + "number to treat as a range, not a point.\n\n"
        for (label, value) in noisiest {
            markdown += "- \(label): \(f(value * 100, 1))%\n"
        }
        markdown += "\nSampling every 16 ms hides transients shorter than a step. A simulator has no "
        markdown += "ProMotion and its Metal device differs from the phone's; compare runs, not devices.\n"

        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true)
        let markdownURL = URL(fileURLWithPath: directory).appendingPathComponent("report.md")
        try markdown.write(to: markdownURL, atomically: true, encoding: .utf8)

        var jsonJourneys: [[String: Any]] = []
        for journey in journeys {
            jsonJourneys.append([
                "name": journey.name, "latencyLabel": journey.latencyLabel,
                "notes": journey.notes, "runs": journey.runs,
            ])
        }
        let json: [String: Any] = [
            "device": device, "journeys": jsonJourneys,
            "noise": Dictionary(uniqueKeysWithValues: noise.map { ($0.0, $0.1) }),
        ]
        let data = try JSONSerialization.data(
            withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("report.json"))

        print(markdown)
    }
}
