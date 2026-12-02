import Foundation
import PaseoStore
import XCTest

@testable import PaseoUI

/// Measures what one reveal step costs while a long text-only reply streams. Each step appends
/// one line and runs the production render pipeline over the current text — `ClaudeRevealProse`'s
/// own `StreamingProsePipeline` (splitter and tail stabilizer), `RichPiecesCache` and the
/// `MarkdownDocumentModel` parses — then reads the `stream.split`, `md.parse` and `rich.pieces`
/// spans from `PaseoPerf` for the step.
///
/// The pipeline is driven directly rather than through a hosted window: a package test host has
/// no active scene, so the pacing clock would never release the text. The split/stabilize half is
/// the production type, not a copy; only the view layer is omitted. A measurement, not a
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
        var splitCount: Int
        var splitTotalMs: Double
        /// Parts the step rendered (sealed head parts plus the tail).
        var parts: Int
        var tailChars: Int

        var costMs: Double { parseTotalMs + piecesTotalMs + splitTotalMs }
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
        var medianSplitMs: Double { Self.percentile(steps.map(\.splitTotalMs), 0.5) }
        var maxTailChars: Int { steps.map(\.tailChars).max() ?? 0 }

        static func percentile(_ values: [Double], _ fraction: Double) -> Double {
            guard !values.isEmpty else { return 0 }
            let sorted = values.sorted()
            let index = min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded()))
            return sorted[index]
        }
    }

    /// The plain prose reply is the one the lane's before/after cost comparison uses. The rich
    /// reply adds the units that exercise the rich-piece split (a fenced code block and a
    /// standalone file line), so a regression in that half cannot hide behind prose-only steps.
    private enum Fixture {
        case prose
        case rich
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
        let rich = measure(targetBytes: 8_192, name: "8 KB rich", fixture: .rich)
        let scenarios = [small, large, rich]

        let ratio =
            small.medianCostMs > 0 ? large.medianCostMs / small.medianCostMs : Double.infinity
        let flat = ratio <= 1.5

        var markdown = "# Streaming Markdown harness\n\n"
        markdown += "Each step appends one line and runs the production render pipeline.\n\n"
        markdown += "The rich scenario adds a fenced code block and a standalone file line, "
            + "so the rich-piece split is exercised too.\n\n"
        for scenario in scenarios {
            markdown += "## \(scenario.name)\n\n"
            markdown += "- steps: \(scenario.steps.count)\n"
            markdown += "- median stream.split + md.parse + rich.pieces per step: "
                + String(format: "%.3f ms", scenario.medianCostMs) + "\n"
            markdown += "- p95 per step: " + String(format: "%.3f ms", scenario.p95CostMs) + "\n"
            markdown += "- median md.parse calls per step: "
                + String(format: "%.1f", scenario.medianParseCount) + "\n"
            markdown += "- median rich.pieces calls per step: "
                + String(format: "%.1f", scenario.medianPiecesCount) + "\n"
            markdown += "- median stream.split: "
                + String(format: "%.3f ms", scenario.medianSplitMs) + "\n"
            markdown += "- longest tail seen: \(scenario.maxTailChars) chars\n"
            let worst = scenario.steps.max { $0.costMs < $1.costMs }
            if let worst {
                markdown += "- worst step: \(worst.chars) chars, "
                    + String(format: "%.3f ms", worst.costMs)
                    + ", md.parse x\(worst.parseCount), rich.pieces x\(worst.piecesCount), "
                    + "parts \(worst.parts), tail \(worst.tailChars) chars\n"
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
                        + " (split \(sample.splitCount)x/"
                        + String(format: "%.3f", sample.splitTotalMs)
                        + " ms, parse \(sample.parseCount)x/"
                        + String(format: "%.3f", sample.parseTotalMs)
                        + " ms, pieces \(sample.piecesCount)x/"
                        + String(format: "%.3f", sample.piecesTotalMs)
                        + " ms, parts \(sample.parts), tail \(sample.tailChars))\n")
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
                    "medianSplitMs": scenario.medianSplitMs,
                    "maxTailChars": scenario.maxTailChars,
                    "steps": scenario.steps.map { sample in
                        [
                            "chars": sample.chars, "parseCount": sample.parseCount,
                            "parseTotalMs": sample.parseTotalMs, "parseMaxMs": sample.parseMaxMs,
                            "piecesCount": sample.piecesCount,
                            "piecesTotalMs": sample.piecesTotalMs,
                            "splitCount": sample.splitCount,
                            "splitTotalMs": sample.splitTotalMs,
                            "parts": sample.parts, "tailChars": sample.tailChars,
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

    private func measure(
        targetBytes: Int, name: String, fixture: Fixture = .prose
    ) -> Scenario {
        let reply: String
        switch fixture {
        case .prose:
            reply = Self.makeReply(bytes: targetBytes)
        case .rich:
            reply = Self.makeRichReply(bytes: targetBytes)
        }
        // Each scenario gets its own cache namespace. Both replies share the same seeded prefix,
        // so a shared key would let the 2 KB run warm the 20 KB run and report zero parse calls.
        let home = "streaming-harness-\(name)"
        var pipeline = StreamingProsePipeline()
        // What the view's per-part cache holds: a part is rendered again only when its text moves.
        var partTextByKey: [String: String] = [:]
        var text = ""
        var steps: [StepSample] = []

        for line in Self.lines(of: reply) {
            text += line
            let parts = PaseoPerf.measure("stream.split") {
                pipeline.parts(text, live: true)
            }

            for part in parts {
                if partTextByKey[part.key] != part.text {
                    partTextByKey[part.key] = part.text
                    Self.render(part.text, transient: part.isOpen, home: home)
                }
            }

            let drained = PaseoPerf.drain()
            let split = drained.spans["stream.split"]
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
                    splitCount: split?.count ?? 0,
                    splitTotalMs: (split?.total ?? 0) * 1000,
                    parts: parts.count,
                    tailChars: parts.last?.text.count ?? 0))
        }
        return Scenario(name: name, targetBytes: targetBytes, steps: steps)
    }

    /// The document work `ClaudeRevealProse` does for one part: split its rich pieces, then
    /// parse each Markdown chunk. Only an open part's last Markdown chunk is transient; every
    /// other chunk is a settled piece served by (or stored into) the shared cache.
    private static func render(_ text: String, transient: Bool, home: String) {
        let pieces = PaseoPerf.measure("rich.pieces") {
            RichPiecesCache.pieces(text, home: home, references: nil, transient: transient)
        }
        let markdownIndexes = pieces.indices.filter { index in
            if case .markdown = pieces[index] { true } else { false }
        }
        let openIndex = transient ? markdownIndexes.last : nil
        for index in pieces.indices {
            guard case .markdown(let chunk) = pieces[index] else { continue }
            let source = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
            if source.isEmpty { continue }
            if let openIndex, index == openIndex {
                _ = MarkdownDocumentModel.transient(source, home: home)
            } else {
                _ = MarkdownDocumentModel.cached(source, home: home)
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

    /// The same seeded prose, plus a code fence and a standalone file line every few
    /// paragraphs. Both are rich units: the fence makes `MarkdownDocumentModel` parse code and
    /// the lone path makes `richPieces` emit a file card, so the moving part's rich split is
    /// measured instead of only prose.
    private static func makeRichReply(bytes: Int) -> String {
        var rng = SplitMix64(seed: 0x5EED_F11E)
        var out: [String] = []
        var size = 0
        var index = 0
        while size < bytes {
            let paragraph = SyntheticText.paragraph(&rng, sentences: 2 + rng.int(3))
            out.append(paragraph)
            size += paragraph.utf8.count + 2
            if index % 3 == 2 {
                let rich = """
                    ```swift
                    let total = values.reduce(0, +) // \(index)
                    ```

                    ./Sources/PaseoUI/Conversation/Turn.swift
                    """
                out.append(rich)
                size += rich.utf8.count + 2
            }
            index += 1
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
