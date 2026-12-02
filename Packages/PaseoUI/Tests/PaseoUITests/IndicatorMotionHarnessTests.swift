import Foundation
import XCTest

@testable import PaseoUI

/// Records what a running dot, band and loader draw on each 60 Hz frame while a drawer opens and
/// closes. The values come from the same production clock and drawing functions the views use
/// (`IndicatorHoldClock`, `StatusDot.pulseOpacity`, `ClaudeSweep.phase`); a SwiftUI opacity
/// animation cannot be read back from the layer tree reliably in the test host.
///
/// A measurement, not a pass/fail test: it writes report-indicator.md/.json to `HARNESS_OUT`.
@MainActor
final class IndicatorMotionHarnessTests: XCTestCase {
    private static let frameSeconds = 1.0 / 60.0
    private static let frameCount = 150
    /// The drawer's slide: obscured from this frame until `motionEnd`.
    private static let motionStart = 20
    private static let motionEnd = 44

    private struct FrameSample {
        var frame: Int
        var visible: Bool
        var dotOpacity: Double
        var sweepPhase: Double?
        var butterflyTime: Double
    }

    func testDrawerMotionKeepsIndicatorsInPlace() throws {
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("indicator-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        let zero = Date(timeIntervalSinceReferenceDate: 0)
        var clock = IndicatorHoldClock(held: ClaudeMotion.sweepDelay)
        var samples: [FrameSample] = []
        var lastSweep: Double?

        for frame in 0..<Self.frameCount {
            let date = zero.addingTimeInterval(Double(frame) * Self.frameSeconds)
            let visible = !(frame >= Self.motionStart && frame < Self.motionEnd)
            clock.setRunning(visible, at: date)
            let elapsed = clock.elapsed(at: date)
            let phase = ClaudeSweep.phase(elapsed: elapsed)
            if let phase { lastSweep = phase }
            samples.append(
                FrameSample(
                    frame: frame, visible: visible,
                    dotOpacity: StatusDot.pulseOpacity(elapsed: elapsed),
                    sweepPhase: lastSweep, butterflyTime: elapsed))
        }

        let dotDeltas = zip(samples.dropFirst(), samples).map { pair in
            abs(pair.0.dotOpacity - pair.1.dotOpacity)
        }
        let maxDotDelta = dotDeltas.max() ?? 0
        // The largest step the pulse itself takes on two adjacent 60 Hz frames.
        let normalDotStep = (0...Self.frameCount).map {
            StatusDot.pulseOpacity(elapsed: Double($0) * Self.frameSeconds)
        }
        let maxNormalDotStep = zip(normalDotStep.dropFirst(), normalDotStep).map { pair in
            abs(pair.0 - pair.1)
        }.max() ?? 0

        let sweepDeltas = zip(samples.dropFirst(), samples).compactMap { pair -> Double? in
            guard let a = pair.0.sweepPhase, let b = pair.1.sweepPhase else { return nil }
            return abs(a - b)
        }
        let maxSweepDelta = sweepDeltas.max() ?? 0
        let oneSweepStep =
            ClaudeMotion.statusPeriod * (2.0 / 3.0) / Double(ClaudeMotion.sweepSteps)

        let butterflyDeltas = zip(samples.dropFirst(), samples).map { pair in
            abs(pair.0.butterflyTime - pair.1.butterflyTime)
        }
        let maxButterflyDelta = butterflyDeltas.max() ?? 0
        let butterflyFrame = CrabAnimation.frameSeconds
        let butterflyPhaseDelta = maxButterflyDelta / butterflyFrame

        let reveal = samples[Self.motionEnd]
        let beforeHide = samples[Self.motionStart - 1]
        let revealJump = abs(reveal.dotOpacity - beforeHide.dotOpacity)

        var markdown = "# Running indicator harness\n\n"
        markdown += "Frames: \(Self.frameCount) at 60 Hz; drawer motion obscures \(Self.motionStart)...\(Self.motionEnd).\n\n"
        markdown += "- max frame-to-frame dot opacity delta: "
            + String(format: "%.4f", maxDotDelta)
            + " (one normal pulse step: " + String(format: "%.4f", maxNormalDotStep)
            + ") -> " + (maxDotDelta <= maxNormalDotStep + 0.002 ? "within one step" : "JUMP")
            + "\n"
        markdown += "- dot opacity at first frame after the slide minus last before it: "
            + String(format: "%.4f", revealJump) + "\n"
        markdown += "- max frame-to-frame sweep phase delta: "
            + String(format: "%.4f", maxSweepDelta)
            + " (one sweep step: " + String(format: "%.4f", oneSweepStep)
            + ") -> " + (maxSweepDelta <= oneSweepStep * 1.5 ? "no discontinuity" : "JUMP")
            + "\n"
        markdown += "- max butterfly clock step: " + String(format: "%.4f s", maxButterflyDelta)
            + String(format: " (%.2f crab frames)", butterflyPhaseDelta) + "\n\n"
        markdown += "## Frames around the drawer motion\n\n"
        for sample in samples[(Self.motionStart - 4)..<(Self.motionEnd + 4)] {
            markdown +=
                "frame \(sample.frame) \(sample.visible ? "visible" : "held"): dot "
                + String(format: "%.3f", sample.dotOpacity) + ", sweep "
                + (sample.sweepPhase.map { String(format: "%.3f", $0) } ?? "rest")
                + ", butterfly t " + String(format: "%.3f", sample.butterflyTime) + "\n"
        }
        try markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report-indicator.md"),
            atomically: true, encoding: .utf8)

        let json: [String: Any] = [
            "frames": Self.frameCount,
            "motionStart": Self.motionStart,
            "motionEnd": Self.motionEnd,
            "maxDotDelta": maxDotDelta,
            "maxNormalDotStep": maxNormalDotStep,
            "revealJump": revealJump,
            "maxSweepDelta": maxSweepDelta,
            "oneSweepStep": oneSweepStep,
            "maxButterflyDelta": maxButterflyDelta,
            "samples": samples.map { sample in
                [
                    "frame": sample.frame, "visible": sample.visible,
                    "dotOpacity": sample.dotOpacity,
                    "sweepPhase": sample.sweepPhase.map { $0 as Any } ?? NSNull(),
                    "butterflyTime": sample.butterflyTime,
                ] as [String: Any]
            },
        ]
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted])
        try data.write(
            to: URL(fileURLWithPath: (outDirectory as NSString).appendingPathComponent(
                "report-indicator.json")))

        print(
            "INDICATOR-HARNESS dotDelta=\(String(format: "%.4f", maxDotDelta)) "
                + "normalStep=\(String(format: "%.4f", maxNormalDotStep)) "
                + "sweepDelta=\(String(format: "%.4f", maxSweepDelta))")
    }
}
