import Foundation
import PaseoStore
import XCTest

@testable import PaseoUI

/// Measures what one reveal step costs while a long text-only reply streams. Each step appends
/// one line and runs the production render pipeline over the current text — the same splitter,
/// tail stabilizer, `RichPiecesCache` split and `MarkdownDocumentModel` parses that
/// `ClaudeRevealProse` runs for that frame — then reads the `md.parse` / `rich.pieces` spans
/// from `PaseoPerf` for the step.
///
/// The pipeline is driven directly rather than through a hosted window: a package test host has
/// no active scene, so the pacing clock would never release the text. A measurement, not a
/// pass/fail test; it writes report-streaming.md/.json to `HARNESS_OUT`.
@MainActor
final class StreamingRenderHarnessTests: XCTestCase {
    private struct StepSample {
        var chars: Int
        var parseCount: Int
        var parseTotalMs: Double
        var parseMaxMs: Double
        var piecesCount: Int
        var piecesTotalMs: Double
        /// Head parts the step rendered (zero head means the whole text is the tail).
        var headParts: Int
        var tailChars: Int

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
        var medianPiecesCount: Double {
            Self.percentile(steps.map { Double($0.piecesCount) }, 0.5)
        }
        var maxTailChars: Int { steps.map(\.tailChars).max() ?? 0 }

        static func percentile(_ values: [Double], _ fraction: Double) -> Double {
            guard !values.isEmpty else { return 0 }
            let sorted = values.sorted()
            let index = min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded()))
            return sorted[index]
        }
    }

    func testStreamsLongTextReply() async throws {
        // A package test cannot pass launch arguments to its host process. Nothing reads
        // PaseoPerf before this test runs.
        setenv("PASEO_PERF", "1", 1)
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("streaming-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        let small = measure(targetBytes: 2_048, name: "2 KB")
        let large = measure(targetBytes: 20_480, name: "20 KB")
        let scenarios = [small, large]

        let ratio =
            small.medianCostMs > 0 ? large.medianCostMs / small.medianCostMs : Double.infinity
        let flat = ratio <= 1.5

        var markdown = "# Streaming Markdown harness\n\n"
        markdown += "Each step appends one line and runs the production render pipeline.\n\n"
        for scenario in scenarios {
            markdown += "## \(scenario.name)\n\n"
            markdown += "- steps: \(scenario.steps.count)\n"
            markdown += "- median md.parse + rich.pieces per step: "
                + String(format: "%.3f ms", scenario.medianCostMs) + "\n"
            markdown += "- p95 per step: " + String(format: "%.3f ms", scenario.p95CostMs) + "\n"
            markdown += "- median md.parse calls per step: "
                + String(format: "%.1f", scenario.medianParseCount) + "\n"
            markdown += "- median rich.pieces calls per step: "
                + String(format: "%.1f", scenario.medianPiecesCount) + "\n"
            markdown += "- longest tail seen: \(scenario.maxTailChars) chars\n"
            let worst = scenario.steps.max { $0.costMs < $1.costMs }
            if let worst {
                markdown += "- worst step: \(worst.chars) chars, "
                    + String(format: "%.3f ms", worst.costMs)
                    + ", md.parse x\(worst.parseCount), rich.pieces x\(worst.piecesCount), "
                    + "head parts \(worst.headParts), tail \(worst.tailChars) chars\n"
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
                        + " ms, head \(sample.headParts), tail \(sample.tailChars))\n")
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
                    "medianPiecesCount": scenario.medianPiecesCount,
                    "maxTailChars": scenario.maxTailChars,
                    "steps": scenario.steps.map { sample in
                        [
                            "chars": sample.chars, "parseCount": sample.parseCount,
                            "parseTotalMs": sample.parseTotalMs, "parseMaxMs": sample.parseMaxMs,
                            "piecesCount": sample.piecesCount,
                            "piecesTotalMs": sample.piecesTotalMs,
                            "headParts": sample.headParts, "tailChars": sample.tailChars,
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

    private func measure(targetBytes: Int, name: String) -> Scenario {
        let reply = Self.makeReply(bytes: targetBytes)
        var splitter = StreamingMarkdownSplitter()
        var stabilizer = StreamingMarkdownStabilizer()
        // What the view's per-part cache holds: a sealed part's split is reused.
        var partTextByStart: [Int: String] = [:]
        var text = ""
        var steps: [StepSample] = []

        for line in Self.lines(of: reply) {
            text += line
            let split = splitter.split(text)

            var start = 0
            for part in split.head {
                if partTextByStart[start] != part {
                    partTextByStart[start] = part
                    Self.render(part, transient: false)
                }
                start += part.count
            }

            let tail = stabilizer.stabilize(split.tail)
            let tailChars = tail.count
            if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Self.render(tail, transient: true)
            }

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
                    headParts: split.head.count,
                    tailChars: tailChars))
        }
        return Scenario(name: name, targetBytes: targetBytes, steps: steps)
    }

    /// The document work `ClaudeRevealProse` does for one part: split its rich pieces, then
    /// parse each Markdown chunk (cached for a sealed head, transient for the tail).
    private static func render(_ text: String, transient: Bool) {
        let pieces = RichPiecesCache.pieces(text, home: nil, references: nil, transient: transient)
        for piece in pieces {
            guard case .markdown(let chunk) = piece else { continue }
            let source = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
            if source.isEmpty { continue }
            if transient {
                _ = MarkdownDocumentModel.transient(source)
            } else {
                _ = MarkdownDocumentModel.cached(source)
            }
        }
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
            if character == "\n" || character == "\r" || character == "\r\n" {
                lines.append(current)
                current = ""
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }
}
