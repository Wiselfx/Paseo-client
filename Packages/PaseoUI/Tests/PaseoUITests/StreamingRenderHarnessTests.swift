import Foundation
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// Measures the cost of one reveal step while a long text-only reply streams through the real
/// `ClaudeRevealProse`. It hosts the production view in a 393x852 window, appends one line per
/// step, and reads the `md.parse` / `rich.pieces` spans and `Markdown` body evaluations from
/// `PaseoPerf` for that step.
///
/// A measurement, not a pass/fail test: it writes report-streaming.md/.json to `HARNESS_OUT` and
/// never fails on the bug. Compare the 2 KB and 20 KB per-step costs: after the head/tail split
/// they should be flat, because each step parses only the open tail.
@MainActor
final class StreamingRenderHarnessTests: XCTestCase {
    private static let screen = CGRect(x: 0, y: 0, width: 393, height: 852)
    private static let stepPause = Duration.milliseconds(45)

    private struct StepSample {
        var chars: Int
        var parseCount: Int
        var parseTotalMs: Double
        var parseMaxMs: Double
        var piecesCount: Int
        var piecesTotalMs: Double
        var markdownBodies: Int
        var proseBodies: Int

        var costMs: Double { parseTotalMs + piecesTotalMs }
    }

    private struct Scenario {
        var name: String
        var targetBytes: Int
        var steps: [StepSample]

        var medianCostMs: Double { Self.percentile(steps.map(\.costMs), 0.5) }
        var p95CostMs: Double { Self.percentile(steps.map(\.costMs), 0.95) }
        var medianParseCount: Double {
            Self.percentile(steps.map { Double($0.parseCount) }, 0.5)
        }
        var medianMarkdownBodies: Double {
            Self.percentile(steps.map { Double($0.markdownBodies) }, 0.5)
        }

        static func percentile(_ values: [Double], _ fraction: Double) -> Double {
            guard !values.isEmpty else { return 0 }
            let sorted = values.sorted()
            let index = min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded()))
            return sorted[index]
        }
    }

    func testStreamsLongTextReply() async throws {
        // A package test cannot pass launch arguments to its host process. Nothing reads
        // PaseoPerf before this test hosts a view, so its lazy `enabled` sees this.
        setenv("PASEO_PERF", "1", 1)
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("streaming-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        let small = try await measure(targetBytes: 2_048, name: "2 KB")
        let large = try await measure(targetBytes: 20_480, name: "20 KB")
        let scenarios = [small, large]

        let ratio =
            small.medianCostMs > 0 ? large.medianCostMs / small.medianCostMs : Double.infinity
        let flat = ratio <= 1.5

        var markdown = "# Streaming Markdown harness\n\n"
        markdown += "Each step appends one line and drains PaseoPerf for that step.\n\n"
        for scenario in scenarios {
            markdown += "## \(scenario.name)\n\n"
            markdown += "- steps: \(scenario.steps.count)\n"
            markdown += "- median md.parse + rich.pieces per step: "
                + String(format: "%.3f ms", scenario.medianCostMs) + "\n"
            markdown += "- p95 per step: " + String(format: "%.3f ms", scenario.p95CostMs) + "\n"
            markdown += "- median md.parse calls per step: "
                + String(format: "%.1f", scenario.medianParseCount) + "\n"
            markdown += "- median Markdown body evaluations per step: "
                + String(format: "%.1f", scenario.medianMarkdownBodies) + "\n"
            let worst = scenario.steps.max { $0.costMs < $1.costMs }
            if let worst {
                markdown += "- worst step: \(worst.chars) chars, "
                    + String(format: "%.3f ms", worst.costMs)
                    + ", md.parse x\(worst.parseCount), rich.pieces x\(worst.piecesCount)\n"
            }
            markdown += "\n"
        }
        markdown += "## Verdict\n\n"
        markdown += "20 KB / 2 KB median per-step cost: "
            + String(format: "%.2f", ratio) + " (target <= 1.5: "
            + (flat ? "flat" : "still growing") + ")\n"

        let report = NSMutableString()
        report.append(markdown)
        report.append("\n")
        for scenario in scenarios {
            report.append("### \(scenario.name) steps\n\n")
            for sample in scenario.steps {
                report.append(
                    "step \(sample.chars) chars: "
                        + String(format: "%.3f ms", sample.costMs)
                        + " (parse \(sample.parseCount)x/"
                        + String(format: "%.3f", sample.parseTotalMs)
                        + " ms, pieces \(sample.piecesCount)x/"
                        + String(format: "%.3f", sample.piecesTotalMs)
                        + " ms, markdown bodies \(sample.markdownBodies))\n")
            }
            report.append("\n")
        }
        try "\(report)".write(
            toFile: (outDirectory as NSString).appendingPathComponent("report-streaming.md"),
            atomically: true, encoding: .utf8)

        let json: [String: Any] = [
            "scenarios": scenarios.map { scenario in
                [
                    "name": scenario.name,
                    "targetBytes": scenario.targetBytes,
                    "medianCostMs": scenario.medianCostMs,
                    "p95CostMs": scenario.p95CostMs,
                    "medianParseCount": scenario.medianParseCount,
                    "medianMarkdownBodies": scenario.medianMarkdownBodies,
                    "steps": scenario.steps.map { sample in
                        [
                            "chars": sample.chars, "parseCount": sample.parseCount,
                            "parseTotalMs": sample.parseTotalMs, "parseMaxMs": sample.parseMaxMs,
                            "piecesCount": sample.piecesCount,
                            "piecesTotalMs": sample.piecesTotalMs,
                            "markdownBodies": sample.markdownBodies,
                            "proseBodies": sample.proseBodies,
                        ] as [String: Any]
                    },
                ] as [String: Any]
            },
            "ratio": ratio,
            "flat": flat,
        ]
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted])
        try data.write(
            to: URL(fileURLWithPath: (outDirectory as NSString).appendingPathComponent(
                "report-streaming.json")))

        print("STREAMING-HARNESS ratio=\(String(format: "%.2f", ratio)) flat=\(flat)")
    }

    // MARK: - One scenario

    private func measure(targetBytes: Int, name: String) async throws -> Scenario {
        let reply = Self.makeReply(bytes: targetBytes)
        let lines = Self.lines(of: reply)

        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({
            $0 as? UIWindowScene
        }).first {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: Self.screen)
        }
        let host = UIHostingController(rootView: Self.root(markdown: ""))
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        var text = ""
        var steps: [StepSample] = []
        // The first line is painted on appear; the rest are paced reveals like a real reply.
        for (index, line) in lines.enumerated() {
            text += line
            host.rootView = Self.root(markdown: text)
            host.view.setNeedsLayout()
            window.layoutIfNeeded()
            if index > 0 {
                try await Task.sleep(for: Self.stepPause)
            } else {
                try await Task.sleep(for: .milliseconds(120))
            }
            window.layoutIfNeeded()
            let drained = PaseoPerf.drain()
            let parse = drained.spans["md.parse"]
            let pieces = drained.spans["rich.pieces"]
            steps.append(
                StepSample(
                    chars: text.count,
                    parseCount: parse?.count ?? 0,
                    parseTotalMs: (parse?.total ?? 0) * 1000,
                    parseMaxMs: (parse?.max ?? 0) * 1000,
                    piecesCount: pieces?.count ?? 0,
                    piecesTotalMs: (pieces?.total ?? 0) * 1000,
                    markdownBodies: drained.bodies["Markdown"] ?? 0,
                    proseBodies: drained.bodies["RevealProse"] ?? 0))
        }
        return Scenario(name: name, targetBytes: targetBytes, steps: steps)
    }

    private static func root(markdown: String) -> ClaudeRevealProse {
        ClaudeRevealProse(
            markdown: markdown,
            theme: ClaudeMarkdownTheme(),
            onAction: { _ in },
            isStreaming: true,
            revealKey: "streaming-harness",
            revealsFresh: true)
    }

    // MARK: - Fixture

    /// Deterministic prose, no URLs or images: one text segment, the shape of a long answer.
    private static func makeReply(bytes: Int) -> String {
        var rng = SplitMix64(seed: 0x5EED_5EED)
        var out: [String] = []
        var size = 0
        while size < bytes {
            let paragraph = SyntheticText.paragraph(&rng, sentences: 2 + rng.int(3))
            out.append(paragraph)
            size += paragraph.utf8.count + 2
        }
        return out.joined(separator: "\n\n")
    }

    /// Lines including their trailing newline, so each step completes a line.
    private static func lines(of text: String) -> [String] {
        var lines: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == "\n" {
                lines.append(current)
                current = ""
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }
}
