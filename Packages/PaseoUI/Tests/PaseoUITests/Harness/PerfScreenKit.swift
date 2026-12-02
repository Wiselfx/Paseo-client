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

    /// Waits until the transcript's content size and item count have stopped changing for `quiet`.
    /// The check runs on the display link (no polling). `settledAt` is the presentation timestamp of
    /// the last observed change, i.e. the start of the quiet window, so a caller's latency does not
    /// carry the quiet wait itself.
    static func waitUntilSettled(
        _ collectionView: TranscriptCollectionView, engine: TranscriptEngine,
        quiet: Duration = .milliseconds(300), timeout: Duration = .seconds(20)
    ) async -> PerfSettleResult {
        let waiter = PerfSettleWaiter(
            collectionView: collectionView, engine: engine,
            quiet: seconds(quiet), timeout: seconds(timeout))
        return await waiter.wait()
    }

    static func seconds(_ duration: Duration) -> CFTimeInterval {
        Double(duration.components.seconds)
            + Double(duration.components.attoseconds) / 1_000_000_000_000_000_000
    }

    /// Yields the main actor until the main queue has drained (a few turns), so UIKit finishes a
    /// window teardown before the next journey's numbers begin. Not a fixed sleep.
    static func waitForMainQueueIdle() async {
        for _ in 0..<4 {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    /// Hides the window, drops its root and waits for the main queue to finish the teardown.
    static func release(_ window: UIWindow) async {
        tearDown(window)
        await waitForMainQueueIdle()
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

struct PerfSettleResult {
    /// True when the transcript had at least one item (the quiet window may or may not have
    /// completed before the timeout).
    let settled: Bool
    /// Presentation timestamp of the last content-size or item-count change.
    let settledAt: CFTimeInterval
}

/// Display-link-driven settle detector. A change to the transcript's content size or item count
/// restarts a quiet window; the result carries the timestamp of the last change, and a fallback
/// task guarantees the wait ends even if no frame arrives.
@MainActor
private final class PerfSettleWaiter: NSObject {
    private let collectionView: TranscriptCollectionView
    private let engine: TranscriptEngine
    private let quiet: CFTimeInterval
    private let timeout: CFTimeInterval

    private var link: CADisplayLink?
    private var continuation: CheckedContinuation<PerfSettleResult, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var lastSize = CGSize.zero
    private var lastItems = -1
    private var lastChangeAt: CFTimeInterval = 0
    private var sawBaseline = false
    private var deadline: CFTimeInterval = 0
    private var finished = false

    init(
        collectionView: TranscriptCollectionView, engine: TranscriptEngine,
        quiet: CFTimeInterval, timeout: CFTimeInterval
    ) {
        self.collectionView = collectionView
        self.engine = engine
        self.quiet = quiet
        self.timeout = timeout
    }

    func wait() async -> PerfSettleResult {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let now = CACurrentMediaTime()
            lastChangeAt = now
            deadline = now + timeout
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
            timeoutTask = Task { @MainActor [weak self] in
                guard let self else { return }
                try? await Task.sleep(for: .seconds(self.timeout + 0.5))
                self.finish(
                    settled: !self.engine.items.isEmpty, settledAt: self.lastChangeAt)
            }
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard !finished else { return }
        let size = collectionView.contentSize
        let items = engine.items.count
        if !sawBaseline || size != lastSize || items != lastItems {
            sawBaseline = true
            lastSize = size
            lastItems = items
            lastChangeAt = link.timestamp
        }
        let now = CACurrentMediaTime()
        if sawBaseline && now - lastChangeAt >= quiet {
            finish(settled: items > 0, settledAt: lastChangeAt)
        } else if now >= deadline {
            finish(settled: items > 0, settledAt: lastChangeAt)
        }
    }

    private func finish(settled: Bool, settledAt: CFTimeInterval) {
        guard !finished else { return }
        finished = true
        timeoutTask?.cancel()
        timeoutTask = nil
        link?.invalidate()
        link = nil
        continuation?.resume(returning: PerfSettleResult(settled: settled, settledAt: settledAt))
        continuation = nil
    }
}

// MARK: - Report

struct PerfJourneyReport {
    let name: String
    var notes: [String]
    var runs: [[String: Any]]
    /// The table's headline metric, e.g. "settled".
    let latencyLabel: String
    /// Unit of the headline metric: "ms", "%" or "x".
    let latencyUnit: String
    /// Leading runs that are one-time warmups: reported, but excluded from the summary medians.
    let warmupRuns: Int

    init(
        name: String, notes: [String], runs: [[String: Any]], latencyLabel: String,
        latencyUnit: String = "ms", warmupRuns: Int = 0
    ) {
        self.name = name
        self.notes = notes
        self.runs = runs
        self.latencyLabel = latencyLabel
        self.latencyUnit = latencyUnit
        self.warmupRuns = warmupRuns
    }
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

    /// The runs the summary medians use: warmup runs stay in the per-run tables but do not pull a
    /// first-use outlier into the headline. A journey with a warmup is summarised as two rows, so
    /// the first-use cost and the steady state are never averaged into one misleading number.
    private static func summaryRows(
        _ journey: PerfJourneyReport
    ) -> [(runs: [[String: Any]], label: String)] {
        guard journey.warmupRuns > 0, journey.runs.count > journey.warmupRuns else {
            return [(journey.runs, "")]
        }
        return [
            (Array(journey.runs.prefix(journey.warmupRuns)), " (first use, warmup)"),
            (Array(journey.runs.dropFirst(journey.warmupRuns)), " (steady)"),
        ]
    }

    private static func summaryRuns(_ journey: PerfJourneyReport) -> [[String: Any]] {
        guard journey.warmupRuns > 0, journey.runs.count > journey.warmupRuns else {
            return journey.runs
        }
        return Array(journey.runs.dropFirst(journey.warmupRuns))
    }

    private static func spread(
        _ values: [Double]
    ) -> (minimum: Double, median: Double, maximum: Double, cv: Double) {
        guard !values.isEmpty else { return (0, 0, 0, 0) }
        return (
            values.min() ?? 0, PerfHarness.median(values), values.max() ?? 0,
            PerfHarness.coefficientOfVariation(values))
    }

    private static func frameValue(_ run: [String: Any], _ key: String) -> Double {
        number((run["frames"] as? [String: Any])?[key])
    }

    private static func formatLatency(_ value: Double, _ unit: String) -> String {
        unit == "%" ? "\(f(value, 1))%" : "\(f(value)) \(unit)"
    }

    static func write(
        _ journeys: [PerfJourneyReport], device: String, directory: String
    ) throws {
        var markdown = "# Paseo performance baseline\n\n\(device)\n\n"
        markdown +=
            "Every journey runs the production views in a phone-sized window; data is decoded by "
            + "the production response types. Frame pacing is a CADisplayLink on the main run loop "
            + "(budget = the display link's own); a hitch is an interval over 1.5 budgets. The "
            + "`@16.7` columns repeat the same arithmetic against a fixed 60 Hz budget, because the "
            + "composer window sometimes coalesces to ~27 ms and the link's own budget then flatters "
            + "it. Memory is `TASK_VM_INFO.phys_footprint`, sampled every 50 ms; `mem Δ MB` is the "
            + "peak minus the journey's start, so a later journey's inherited high-water mark does "
            + "not hide its own growth. Body counts come from the production `PaseoPerf` counters, "
            + "forced on in the test process only. Simulator numbers are not device numbers; use "
            + "them to rank and to compare revisions.\n\n"
        markdown +=
            "**Fixture host, not a real daemon.** Every journey talks to an in-process "
            + "`PerfDaemonClient` that answers only the agent directory, workspaces, timeline pages "
            + "and the timeline subscription. The terminal journey's echo is scripted from the "
            + "fixture (the typed byte is sent straight back), so it exercises the draw path but not "
            + "line-discipline echo or a real round trip. Image bytes and the real WebSocket decode "
            + "are not exercised. The first-mount and terminal numbers will move once a real host "
            + "is attached; the others measure view and store work that does not depend on the wire.\n\n"

        markdown += "## Summary\n\n"
        markdown +=
            "| Journey | Latency | p50 frame | p95 frame | hitches | hitch time | hitches@16.7 | hitch@16.7 | mem Δ MB | peak MB |\n"
        markdown += "|---|---|---|---|---|---|---|---|---|---|\n"
        for journey in journeys {
            for row in summaryRows(journey) {
                let runs = row.runs
                let latencies = runs.map { number($0[journey.latencyLabel]) }
                let p50 = runs.map { frameValue($0, "p50ms") }
                let p95 = runs.map { frameValue($0, "p95ms") }
                let hitches = runs.map { frameValue($0, "hitches") }
                let hitchRatio = runs.map { frameValue($0, "hitchTimeRatio") }
                let referenceHitches = runs.map { frameValue($0, "referenceHitches") }
                let referenceRatio = runs.map { frameValue($0, "referenceHitchTimeRatio") }
                let delta = runs.map { run -> Double in
                    if let value = run["memoryDeltaMB"] { return number(value) }
                    return number(run["peakMB"])
                }
                let peak = runs.map { number($0["peakMB"]) }
                let latencyText = formatLatency(
                    PerfHarness.median(latencies), journey.latencyUnit)
                markdown +=
                    "| \(journey.name + row.label) | \(latencyText) (\(journey.latencyLabel)) | "
                    + "\(f(PerfHarness.median(p50))) ms | \(f(PerfHarness.median(p95))) ms | "
                    + "\(Int(PerfHarness.median(hitches))) | "
                    + "\(f(PerfHarness.median(hitchRatio) * 100, 1))% | "
                    + "\(Int(PerfHarness.median(referenceHitches))) | "
                    + "\(f(PerfHarness.median(referenceRatio) * 100, 1))% | "
                    + "\(f(PerfHarness.median(delta), 1)) | \(f(PerfHarness.median(peak), 1)) |\n"
            }
        }
        if journeys.contains(where: { $0.warmupRuns > 0 }) {
            markdown +=
                "\nA journey with a warmup is shown twice: first use (the leading warmup run) and "
                + "steady state (the rest). The two are never averaged into one headline.\n"
        }

        // Run-to-run spread and noise floor. Three repetitions cannot resolve a small change; this
        // table is what later waves compare against instead of treating a median as a point.
        markdown += "\n## Run-to-run spread and noise floor\n\n"
        markdown +=
            "min / median / max across the summary runs, and coefficient of variation (stdev / "
            + "mean). A change smaller than the CV for that metric is not distinguishable from run "
            + "noise in this sample.\n\n"
        markdown += "| Journey | metric | min | median | max | CV |\n"
        markdown += "|---|---|---|---|---|---|\n"
        var spreadJSON: [[String: Any]] = []
        for journey in journeys {
            let runs = summaryRuns(journey)
            let metrics: [(String, [Double])] = [
                (journey.latencyLabel, runs.map { number($0[journey.latencyLabel]) }),
                ("p95frameMs", runs.map { frameValue($0, "p95ms") }),
                ("hitches", runs.map { frameValue($0, "hitches") }),
                ("hitchTimeRatio", runs.map { frameValue($0, "hitchTimeRatio") }),
                ("referenceHitchTimeRatio",
                 runs.map { frameValue($0, "referenceHitchTimeRatio") }),
                ("memoryDeltaMB", runs.map { number($0["memoryDeltaMB"]) }),
            ]
            var journeyNoise: [String: Any] = [:]
            for (label, values) in metrics {
                let stats = spread(values)
                markdown +=
                    "| \(journey.name) | \(label) | \(f(stats.minimum, 2)) | "
                    + "\(f(stats.median, 2)) | \(f(stats.maximum, 2)) | "
                    + "\(f(stats.cv * 100, 1))% |\n"
                journeyNoise[label] = [
                    "min": stats.minimum, "median": stats.median, "max": stats.maximum,
                    "cv": stats.cv,
                ]
            }
            spreadJSON.append(["name": journey.name, "metrics": journeyNoise])
        }

        var noise: [(String, Double)] = []
        for journey in journeys {
            let runs = summaryRuns(journey)
            let latencies = runs.map { number($0[journey.latencyLabel]) }
            noise.append((journey.name + " " + journey.latencyLabel,
                          PerfHarness.coefficientOfVariation(latencies)))
            let p95 = runs.map { number(($0["frames"] as? [String: Any])?["p95ms"]) }
            noise.append((journey.name + " p95 frame",
                          PerfHarness.coefficientOfVariation(p95)))
        }

        for journey in journeys {
            markdown += "\n## \(journey.name)\n\n"
            if !journey.notes.isEmpty {
                markdown += "- " + journey.notes.joined(separator: "\n- ") + "\n\n"
            }
            markdown +=
                "| Run | \(journey.latencyLabel) (\(journey.latencyUnit)) | frames | p50 ms | p95 ms | p99 ms | hitches | dropped | hitch time | hitches@16.7 | hitch@16.7 | worst ms | mem start | mem Δ | mem end | peak MB |\n"
            markdown += "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|\n"
            for (index, run) in journey.runs.enumerated() {
                let frames = run["frames"] as? [String: Any] ?? [:]
                let value = formatLatency(
                    run[journey.latencyLabel] as? Double ?? 0, journey.latencyUnit)
                markdown +=
                    "| \(index + 1)\(index < journey.warmupRuns ? " (warmup)" : "") | \(value) | "
                    + "\(frames["frames"] as? Int ?? 0) | \(f(frames["p50ms"] as? Double ?? 0)) | "
                    + "\(f(frames["p95ms"] as? Double ?? 0)) | \(f(frames["p99ms"] as? Double ?? 0)) | "
                    + "\(frames["hitches"] as? Int ?? 0) | \(frames["droppedFrames"] as? Int ?? 0) | "
                    + "\(f((frames["hitchTimeRatio"] as? Double ?? 0) * 100, 1))% | "
                    + "\(frames["referenceHitches"] as? Int ?? 0) | "
                    + "\(f((frames["referenceHitchTimeRatio"] as? Double ?? 0) * 100, 1))% | "
                    + "\(f(frames["worstMs"] as? Double ?? 0)) | "
                    + "\(f(run["memoryStartMB"] as? Double ?? 0, 1)) | "
                    + "\(f(run["memoryDeltaMB"] as? Double ?? 0, 1)) | "
                    + "\(f(run["memoryEndMB"] as? Double ?? 0, 1)) | "
                    + "\(f(run["peakMB"] as? Double ?? 0, 1)) |\n"
            }
            if journey.warmupRuns > 0 {
                markdown +=
                    "\nRun 1 is the process's first-use warmup; summary medians exclude it and "
                    + "cover runs 2-\(journey.runs.count).\n"
            }

            // Everything the journey measured beyond the fixed columns.
            let extraKeys = Set(journey.runs.flatMap { $0.keys }).subtracting([
                journey.latencyLabel, "frames", "peakMB", "memoryStartMB", "memoryDeltaMB",
                "memoryEndMB", "bodies",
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
            "Coefficient of variation across the runs (stdev / mean). Anything above ~20% is a "
            + "number to treat as a range, not a point; the spread table above has every metric.\n\n"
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
                "latencyUnit": journey.latencyUnit, "warmupRuns": journey.warmupRuns,
                "notes": journey.notes, "runs": journey.runs,
            ])
        }
        let json: [String: Any] = [
            "device": device, "journeys": jsonJourneys, "spread": spreadJSON,
            "noise": Dictionary(uniqueKeysWithValues: noise.map { ($0.0, $0.1) }),
        ]
        let data = try JSONSerialization.data(
            withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("report.json"))

        print(markdown)
    }
}
