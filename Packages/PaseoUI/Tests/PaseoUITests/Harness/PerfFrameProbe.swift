import QuartzCore
import UIKit

/// Frame pacing measured where the user sees it: a `CADisplayLink` on the main run loop in common
/// modes, started before the interaction and stopped after it. A hitch is a presented interval
/// later than 1.5 display budgets; the hitch time ratio is the summed lateness over the window.
///
/// Two budgets are reported. The display link's own budget is what the system actually scheduled
/// (the composer window sometimes coalesces to ~27 ms, and measuring against that says "the frames
/// are on time for a 37 fps link", not "the screen is smooth"). `referenceHitches` and
/// `referenceHitchTimeRatio` repeat the same arithmetic against a fixed 16.67 ms budget, so a
/// journey whose link coalesced can still be compared with a 60 Hz one.
///
/// `nextFrameLatency` is the keystroke-to-frame clock: the caller records `CACurrentMediaTime()`
/// immediately before driving UIKit, then waits for the next display-link tick.
@MainActor
final class PerfFrameProbe: NSObject {
    /// The fixed comparison budget: 60 Hz, the rate the simulator and the phone normally present.
    static let referenceBudget = 1.0 / 60.0

    struct Stats {
        var frames = 0
        var seconds = 0.0
        var fps = 0.0
        var p50 = 0.0
        var p95 = 0.0
        var p99 = 0.0
        var worst = 0.0
        var budget = 1.0 / 60.0
        var hitches = 0
        var droppedFrames = 0
        var hitchTimeRatio = 0.0
        var referenceBudget = 1.0 / 60.0
        var referenceHitches = 0
        var referenceDroppedFrames = 0
        var referenceHitchTimeRatio = 0.0

        var json: [String: Any] {
            [
                "frames": frames, "seconds": seconds, "fps": fps, "p50ms": p50 * 1000,
                "p95ms": p95 * 1000, "p99ms": p99 * 1000, "worstMs": worst * 1000,
                "budgetMs": budget * 1000, "hitches": hitches, "droppedFrames": droppedFrames,
                "hitchTimeRatio": hitchTimeRatio,
                "referenceBudgetMs": referenceBudget * 1000,
                "referenceHitches": referenceHitches,
                "referenceDroppedFrames": referenceDroppedFrames,
                "referenceHitchTimeRatio": referenceHitchTimeRatio,
            ]
        }
    }

    private var link: CADisplayLink?
    private(set) var times: [CFTimeInterval] = []
    private var budgets: [Double] = []
    private var startedAt: CFTimeInterval = 0

    var count: Int { times.count }

    func start() {
        stop()
        times.removeAll(keepingCapacity: true)
        budgets.removeAll(keepingCapacity: true)
        startedAt = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @discardableResult
    func stop() -> Stats {
        link?.invalidate()
        link = nil
        return stats()
    }

    @objc private func tick(_ link: CADisplayLink) {
        times.append(link.timestamp)
        budgets.append(max(link.targetTimestamp - link.timestamp, 0.001))
    }

    /// Waits for the display-link tick that follows `beforeCount`, returning its latency from
    /// `mark`. Nil when no frame arrives within a second (the display link was stopped).
    func nextFrameLatency(after beforeCount: Int, since mark: CFTimeInterval) async -> Double? {
        let deadline = CACurrentMediaTime() + 1
        while times.count <= beforeCount {
            if CACurrentMediaTime() > deadline { return nil }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return times[beforeCount] - mark
    }

    func stats() -> Stats {
        var out = Stats()
        guard times.count > 1 else { return out }
        var intervals: [Double] = []
        intervals.reserveCapacity(times.count - 1)
        var totalHitchSeconds = 0.0
        var totalReferenceHitchSeconds = 0.0
        var budget = 1.0 / 60.0
        let referenceBudget = Self.referenceBudget
        for index in 1..<times.count {
            let interval = times[index] - times[index - 1]
            guard interval > 0, interval < 1 else { continue }
            let budgetHere = index < budgets.count ? budgets[index] : budget
            budget = min(max(budgetHere, 1.0 / 240.0), 1.0 / 30.0)
            intervals.append(interval)
            if interval > budget * 1.5 {
                out.hitches += 1
                out.droppedFrames += max(Int((interval / budget).rounded()) - 1, 1)
                totalHitchSeconds += interval - budget
            }
            if interval > referenceBudget * 1.5 {
                out.referenceHitches += 1
                out.referenceDroppedFrames += max(Int((interval / referenceBudget).rounded()) - 1, 1)
                totalReferenceHitchSeconds += interval - referenceBudget
            }
            out.worst = max(out.worst, interval)
        }
        guard !intervals.isEmpty else { return out }
        let sorted = intervals.sorted()
        func percentile(_ p: Double) -> Double {
            sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]
        }
        let seconds = times[times.count - 1] - times[0]
        out.frames = times.count
        out.seconds = seconds
        out.fps = seconds > 0 ? Double(times.count) / seconds : 0
        out.budget = budget
        out.p50 = percentile(0.5)
        out.p95 = percentile(0.95)
        out.p99 = percentile(0.99)
        out.hitchTimeRatio = seconds > 0 ? totalHitchSeconds / seconds : 0
        out.referenceBudget = referenceBudget
        out.referenceHitchTimeRatio = seconds > 0 ? totalReferenceHitchSeconds / seconds : 0
        return out
    }
}
