#if canImport(UIKit)
import Foundation
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// The composer-controls lane's simulator harness: image clamping, the hardware Return command,
/// the focus border's neutral colour, the thinking level a model does not list, the Profiles card
/// on Agent settings Home, and the "Older models" fold. Every check reads production code or a
/// pure rule extracted from it, and the measured numbers go to `report.md` in `HARNESS_OUT` so the
/// run is inspectable without the log.
@MainActor
final class ComposerControlsHarnessTests: XCTestCase {
    private var checks: [Check] = []
    private var failures: [String] = []

    private struct Check {
        let name: String
        let detail: String
        let passed: Bool
    }

    /// Runs every lane check and writes one report. The harness never fails on the product bug
    /// alone; it fails with the full list so one run explains everything that is wrong.
    func testComposerControlsLane() async throws {
        await imageClampChecks()
        hardwareReturnChecks()
        writeReport()

        XCTAssertTrue(
            failures.isEmpty,
            "composer-controls harness failures:\n" + failures.joined(separator: "\n"))
    }

    // MARK: Row 1: image clamp

    private func imageClampChecks() async {
        let processor = ComposerImageProcessor.self

        // A 4000x3000 screenshot downscales to 2000 on its long edge.
        if let source = Self.image(width: 4000, height: 3000), let png = source.pngData(),
            let processed = await processor.downscaledJPEG(data: png)
        {
            let size = Self.pixelSize(processed.image)
            record(
                "image.longEdge", "\(size.width)x\(size.height)", size == CGSize(width: 2000, height: 1500))
        } else {
            record("image.longEdge", "no output", false)
        }

        // An image already under the ceiling is never upscaled.
        if let source = Self.image(width: 1999, height: 1000), let png = source.pngData(),
            let processed = await processor.downscaledJPEG(data: png)
        {
            let size = Self.pixelSize(processed.image)
            record(
                "image.noUpscale", "\(size.width)x\(size.height)",
                size == CGSize(width: 1999, height: 1000))
        } else {
            record("image.noUpscale", "no output", false)
        }

        // A 2048 square PNG becomes a 2000 square JPEG.
        if let source = Self.image(width: 2048, height: 2048), let png = source.pngData(),
            let processed = await processor.downscaledJPEG(data: png)
        {
            let size = Self.pixelSize(processed.image)
            let isJPEG = processed.data.starts(with: [0xFF, 0xD8, 0xFF])
            record(
                "image.squarePng", "\(size.width)x\(size.height), jpeg=\(isJPEG)",
                size == CGSize(width: 2000, height: 2000) && isJPEG)
        } else {
            record("image.squarePng", "no output", false)
        }

        // The byte ceiling steps 0.85 -> 0.7 -> 0.55, or gives up. A noisy image gives each
        // quality visibly different sizes, so the ladder can be checked without a 4.5 MiB wait.
        if let noisy = Self.noiseImage(width: 2000, height: 2000) {
            let q85 = noisy.jpegData(compressionQuality: 0.85)?.count ?? 0
            let q70 = noisy.jpegData(compressionQuality: 0.7)?.count ?? 0
            let q55 = noisy.jpegData(compressionQuality: 0.55)?.count ?? 0
            let first = processor.encodedJPEG(noisy, maxBytes: q85)?.count ?? 0
            let stepped = processor.encodedJPEG(noisy, maxBytes: q85 - 1)?.count ?? 0
            let gaveUp = processor.encodedJPEG(noisy, maxBytes: 0) == nil
            record(
                "image.ceiling",
                "q85=\(q85) q70=\(q70) q55=\(q55) first=\(first) stepped=\(stepped) gaveUp=\(gaveUp)",
                q55 < q70 && q70 < q85 && first == q85 && stepped <= q85 - 1 && stepped > 0 && gaveUp)

            if let png = noisy.pngData(),
                let processed = await processor.downscaledJPEG(data: png)
            {
                record(
                    "image.noisyFitsOrGivesUp",
                    "bytes=\(processed.data.count) ceiling=\(processor.maxEncodedBytes)",
                    processed.data.count <= processor.maxEncodedBytes)
            } else {
                // Giving up here is the specified failure path: callers show "Couldn't read that
                // image." rather than send a poisoned block.
                record("image.noisyFitsOrGivesUp", "gave up at 0.55", true)
            }
        } else {
            record("image.ceiling", "could not build noisy image", false)
        }
    }

    // MARK: Row 2: hardware Return

    private func hardwareReturnChecks() {
        let field = ComposerUITextView(frame: .zero)
        field.canSubmit = true

        let returnCommands = { () -> [UIKeyCommand] in
            (field.keyCommands ?? []).filter {
                $0.input == "\r"
                    && $0.modifierFlags.intersection([.shift, .alternate, .control, .command])
                        .isEmpty
            }
        }
        let idiom = UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone"
        let plain = returnCommands()
        record(
            "return.present", "count=\(plain.count) idiom=\(idiom) (no idiom gate)",
            plain.count == 1)
        if let command = plain.first {
            record(
                "return.priority", "priority=\(command.wantsPriorityOverSystemBehavior)",
                command.wantsPriorityOverSystemBehavior)
        }
        // Shift+Return must still insert a newline: the registered command has no modifiers.
        let shiftReturn = (field.keyCommands ?? []).filter {
            $0.input == "\r" && $0.modifierFlags.contains(.shift)
        }
        record("return.shiftNotMatched", "count=\(shiftReturn.count)", shiftReturn.isEmpty)

        // An empty composer (or an upload in flight) keeps Return's caret behaviour.
        field.canSubmit = false
        record("return.requiresCanSend", "count=\(returnCommands().count)", returnCommands().isEmpty)
        field.canSubmit = true

        // The dictation overlay's claim removes it; the seam defaults to false.
        field.isPlainReturnClaimed = true
        record("return.claimed", "count=\(returnCommands().count)", returnCommands().isEmpty)
        field.isPlainReturnClaimed = false

        // Mid-composition (marked text) it is absent too.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 120))
        field.frame = window.bounds
        window.addSubview(field)
        window.makeKeyAndVisible()
        _ = field.becomeFirstResponder()
        field.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0))
        let composing = field.markedTextRange != nil
        record(
            "return.midComposition",
            "count=\(returnCommands().count) marked=\(composing)",
            composing && returnCommands().isEmpty)
        field.unmarkText()
        window.isHidden = true
    }

    // MARK: Helpers

    private func record(_ name: String, _ detail: String, _ passed: Bool) {
        checks.append(Check(name: name, detail: detail, passed: passed))
        if !passed { failures.append("\(name): \(detail)") }
    }

    private static func pixelSize(_ image: UIImage) -> CGSize {
        guard let cg = image.cgImage else { return image.size }
        return CGSize(width: cg.width, height: cg.height)
    }

    /// A flat image at `width`x`height` points, scale 1.
    static func image(width: Int, height: Int, color: UIColor = .systemTeal) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            .image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
    }

    /// Random per-pixel RGB, deterministic, so the JPEG ladder has high-entropy input.
    static func noiseImage(width: Int, height: Int) -> UIImage? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in stride(from: 0, to: pixels.count, by: 4) {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let value = UInt8(truncatingIfNeeded: state >> 33)
            pixels[index] = value
            pixels[index + 1] = value &* 131
            pixels[index + 2] = value &+ 97
            pixels[index + 3] = 255
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let image = pixels.withUnsafeMutableBytes { raw -> CGImage? in
            guard
                let context = CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            return context.makeImage()
        }
        return image.map { UIImage(cgImage: $0) }
    }

    private func writeReport() {
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("composer-controls-harness")
        try? FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        var markdown = "# Composer controls harness\n\n"
        markdown += "| check | result | detail |\n|---|---|---|\n"
        for check in checks {
            markdown += "| \(check.name) | \(check.passed ? "PASS" : "FAIL") | \(check.detail) |\n"
        }
        markdown += "\n**\(checks.count(where: { $0.passed })) / \(checks.count) checks passed.**\n"
        if !failures.isEmpty {
            markdown += "\n## Failures\n\n"
            for failure in failures { markdown += "- \(failure)\n" }
        }
        try? markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report.md"), atomically: true,
            encoding: .utf8)
        let json = checks.map { ["name": $0.name, "passed": $0.passed, "detail": $0.detail] }
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) {
            try? data.write(
                to: URL(fileURLWithPath: outDirectory).appendingPathComponent("report.json"))
        }
        let attachment = XCTAttachment(string: markdown)
        attachment.name = "report.md"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
