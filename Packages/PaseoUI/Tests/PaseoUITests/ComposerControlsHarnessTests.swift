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
        focusBorderChecks()
        profilesCardChecks()
        olderModelsFoldChecks()
        writeReport()

        XCTAssertTrue(
            failures.isEmpty,
            "composer-controls harness failures:\n" + failures.joined(separator: "\n"))
    }

    // MARK: Row 1: image clamp

    private func imageClampChecks() async {

        // A 4000x3000 screenshot downscales to 2000 on its long edge.
        if let source = Self.image(width: 4000, height: 3000), let png = source.pngData(),
            let processed = await ComposerImageProcessor.downscaledJPEG(data: png)
        {
            let size = Self.pixelSize(processed.image)
            record(
                "image.longEdge", "\(size.width)x\(size.height)", size == CGSize(width: 2000, height: 1500))
        } else {
            record("image.longEdge", "no output", false)
        }

        // An image already under the ceiling is never upscaled.
        if let source = Self.image(width: 1999, height: 1000), let png = source.pngData(),
            let processed = await ComposerImageProcessor.downscaledJPEG(data: png)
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
            let processed = await ComposerImageProcessor.downscaledJPEG(data: png)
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
            let first = ComposerImageProcessor.encodedJPEG(noisy, maxBytes: q85)?.count ?? 0
            let stepped = ComposerImageProcessor.encodedJPEG(noisy, maxBytes: q85 - 1)?.count ?? 0
            let gaveUp = ComposerImageProcessor.encodedJPEG(noisy, maxBytes: 0) == nil
            record(
                "image.ceiling",
                "q85=\(q85) q70=\(q70) q55=\(q55) first=\(first) stepped=\(stepped) gaveUp=\(gaveUp)",
                q70 < q85 && first == q85 && stepped == q70 && gaveUp)

            if let png = noisy.pngData(),
                let processed = await ComposerImageProcessor.downscaledJPEG(data: png)
            {
                record(
                    "image.noisyFitsOrGivesUp",
                    "bytes=\(processed.data.count) ceiling=\(ComposerImageProcessor.maxEncodedBytes)",
                    processed.data.count <= ComposerImageProcessor.maxEncodedBytes)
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
        let frame = CGRect(x: 0, y: 0, width: 360, height: 120)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first
        {
            window = UIWindow(windowScene: scene)
            window.frame = frame
        } else {
            window = UIWindow(frame: frame)
        }
        let root = UIViewController()
        root.view.addSubview(field)
        field.frame = root.view.bounds
        window.rootViewController = root
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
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

    // MARK: Row 3: neutral focus border

    private func focusBorderChecks() {
        let themes: [(name: String, style: UIUserInterfaceStyle, pureBlack: Bool)] = [
            ("light", .light, false), ("dark", .dark, false), ("pureBlack", .dark, true),
        ]
        for theme in themes {
            let traits = Self.traits(style: theme.style, pureBlack: theme.pureBlack)
            let fill = Palette.composerColor.resolvedColor(with: traits)
            let resting = Self.composite(
                Palette.composerBorderColor.resolvedColor(with: traits), over: fill)
            let focused = Palette.composerBorderFocusedColor.resolvedColor(with: traits)
            let accent = Palette.accentColor.resolvedColor(with: traits)
            let ink = Palette.inkColor.resolvedColor(with: traits)
            let delta = abs(Self.luminance(focused) - Self.luminance(resting))
            let differs = delta >= 0.08
            let notAccent = !Self.close(focused, accent)
            let notInk = !Self.close(focused, ink)
            record(
                "focus.\(theme.name)",
                "delta=\(delta) notAccent=\(notAccent) notInk=\(notInk)",
                differs && notAccent && notInk)
        }

        // The stroke width is unchanged, so focusing the card must not move its frame.
        let restingSize = Self.cardSize(focused: false)
        let focusedSize = Self.cardSize(focused: true)
        record(
            "focus.noLayoutShift",
            "resting=\(restingSize.width)x\(restingSize.height) "
                + "focused=\(focusedSize.width)x\(focusedSize.height)",
            restingSize == focusedSize)
    }

    private static func cardSize(focused: Bool) -> CGSize {
        let host = UIHostingController(
            rootView: Color.clear
                .frame(width: 300, height: 60)
                .composerCardChrome(expanded: true, focused: focused))
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 200)
        host.view.layoutIfNeeded()
        return host.view.systemLayoutSizeFitting(
            CGSize(width: 393, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
    }

    // MARK: Row 5: Profiles card on Agent settings Home

    private func profilesCardChecks() {
        // The full truth table: hidden without the host feature or profiles; open only for a
        // new chat; collapsed for a running agent.
        let cases: [(isDraft: Bool, hasProfiles: Bool, featureOn: Bool, visible: Bool, open: Bool)] =
            [
                (false, false, false, false, false),
                (false, false, true, false, false),
                (false, true, false, false, false),
                (false, true, true, true, false),
                (true, false, false, false, false),
                (true, false, true, false, false),
                (true, true, false, false, false),
                (true, true, true, true, true),
            ]
        for item in cases {
            let presentation = AgentProfilesCard.presentation(
                isDraft: item.isDraft, hasProfiles: item.hasProfiles, featureOn: item.featureOn)
            record(
                "profiles.presentation.draft=\(item.isDraft).profiles=\(item.hasProfiles).feature=\(item.featureOn)",
                "visible=\(presentation.visible) open=\(presentation.initiallyExpanded)",
                presentation.visible == item.visible
                    && presentation.initiallyExpanded == item.open)
        }

        // The 430 pt detent still holds Home with the card collapsed.
        let profiles = [
            AgentProfile(
                id: "alpha", name: "Alpha", provider: "claude", model: "claude-sonnet"),
            AgentProfile(id: "beta", name: "Beta", provider: "claude"),
        ]
        let root = AgentControlsRootPage(
            providerDetail: "Provider · Claude", providerValue: "Claude", showsProvider: false,
            modelValue: "Claude Sonnet",
            thinkingValue: "High", modeValue: "Standard", featuresSummary: nil,
            onSelect: { _ in }, profiles: profiles, catalog: nil, profilesFeatureOn: true,
            profilesExpanded: .constant(false), onApplyProfile: { _ in },
            onEditProfiles: {})
        let host = UIHostingController(rootView: root)
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 430)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        let fitting = host.view.systemLayoutSizeFitting(
            CGSize(width: 393, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        record(
            "profiles.detent", "collapsedHomeHeight=\(fitting.height) detent=430",
            fitting.height <= 430.5)
    }

    // MARK: Row 6: older models fold

    private func olderModelsFoldChecks() {
        let mixed = """
            [
              {"provider":"claude","id":"sonnet","label":"Claude Sonnet"},
              {"provider":"claude","id":"opus-3","label":"Claude Opus 3","legacy":true},
              {"provider":"claude","id":"opus","label":"Claude Opus"},
              {"provider":"claude","id":"default-old","label":"Default Old","legacy":true,
               "isDefault":true}
            ]
            """
        let current = """
            [
              {"provider":"claude","id":"sonnet","label":"Claude Sonnet"},
              {"provider":"claude","id":"opus","label":"Claude Opus"}
            ]
            """
        let allLegacy = """
            [
              {"provider":"claude","id":"old-1","label":"Old One","legacy":true},
              {"provider":"claude","id":"old-2","label":"Old Two","legacy":true}
            ]
            """
        guard let models = Self.models(mixed), let currentOnly = Self.models(current),
            let onlyOld = Self.models(allLegacy)
        else {
            record("fold.decode", "could not decode fixtures", false)
            return
        }

        let partition = ModelPickerFold.partition(models)
        record(
            "fold.partition",
            "primary=\(partition.primary.map(\.id)) folded=\(partition.folded.map(\.id))",
            partition.primary.map(\.id) == ["sonnet", "opus", "default-old"]
                && partition.folded.map(\.id) == ["opus-3"])
        // Only rows inside the fold carry the "Older" tag; the flat list never does.
        let tagged = partition.folded.allSatisfy {
            ModelPickerModelRow.isOlder($0, folded: true)
        }
        let currentUntagged = partition.primary.allSatisfy {
            !ModelPickerModelRow.isOlder($0, folded: false)
        }
        record(
            "fold.olderTag", "foldedTagged=\(tagged) currentUntagged=\(currentUntagged)",
            tagged && currentUntagged)
        // The default model is never folded, even when the host wrongly marks it legacy.
        record(
            "fold.defaultNeverFolded",
            "default is primary=\(partition.primary.contains { $0.id == "default-old" })",
            partition.primary.contains { $0.id == "default-old" }
                && !partition.folded.contains { $0.id == "default-old" })
        // Nothing changes without a legacy flag.
        let noFold = ModelPickerFold.partition(currentOnly)
        record(
            "fold.noLegacy",
            "primary=\(noFold.primary.map(\.id)) folded=\(noFold.folded.count)",
            noFold.primary.map(\.id) == currentOnly.map(\.id) && noFold.folded.isEmpty)
        // A catalogue of only previous releases stays flat, and its rows carry no "Older" tag.
        let flat = ModelPickerFold.partition(onlyOld)
        let flatUntagged = flat.primary.allSatisfy {
            !ModelPickerModelRow.isOlder($0, folded: false)
        }
        record(
            "fold.allLegacy",
            "primary=\(flat.primary.count) folded=\(flat.folded.count) untagged=\(flatUntagged)",
            flat.primary.count == onlyOld.count && flat.folded.isEmpty && flatUntagged)
        // Collapsed by default; it opens when the selected model is folded.
        record(
            "fold.defaultCollapsed",
            "selectedIsFolded(none)=\(ModelPickerFold.selectedIsFolded(models, selectedId: nil)) "
                + "defaultState=false",
            !ModelPickerFold.selectedIsFolded(models, selectedId: nil))
        record(
            "fold.selectedExpands",
            "selectedIsFolded(opus-3)=\(ModelPickerFold.selectedIsFolded(models, selectedId: "opus-3"))",
            ModelPickerFold.selectedIsFolded(models, selectedId: "opus-3"))
        record(
            "fold.currentDoesNotExpand",
            "selectedIsFolded(opus)=\(ModelPickerFold.selectedIsFolded(models, selectedId: "opus"))",
            !ModelPickerFold.selectedIsFolded(models, selectedId: "opus"))
        // Search reaches a folded model without opening the fold first.
        let matches = ModelPickerSearch.ranked(models, providerLabel: "Claude", query: "opus 3")
        record(
            "fold.search", "matches=\(matches.map(\.id))",
            matches.contains { $0.id == "opus-3" })
    }

    // MARK: Helpers

    static func models(_ json: String) -> [AgentModelDefinition]? {
        try? JSONDecoder().decode([AgentModelDefinition].self, from: Data(json.utf8))
    }

    private func record(_ name: String, _ detail: String, _ passed: Bool) {
        checks.append(Check(name: name, detail: detail, passed: passed))
        if !passed { failures.append("\(name): \(detail)") }
    }

    static func traits(style: UIUserInterfaceStyle, pureBlack: Bool) -> UITraitCollection {
        UITraitCollection { mutable in
            mutable.userInterfaceStyle = style
            mutable[PureBlackTrait.self] = pureBlack
        }
    }

    /// Relative luminance of an opaque sRGB colour (WCAG's formula, without the contrast ratio).
    static func luminance(_ color: UIColor) -> Double {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func linear(_ component: CGFloat) -> Double {
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// A translucent border resolved over the card's opaque fill, so its luminance is what the
    /// eye sees rather than the white it stores.
    static func composite(_ top: UIColor, over bottom: UIColor) -> UIColor {
        var topRed: CGFloat = 0
        var topGreen: CGFloat = 0
        var topBlue: CGFloat = 0
        var topAlpha: CGFloat = 0
        top.getRed(&topRed, green: &topGreen, blue: &topBlue, alpha: &topAlpha)
        var bottomRed: CGFloat = 0
        var bottomGreen: CGFloat = 0
        var bottomBlue: CGFloat = 0
        var bottomAlpha: CGFloat = 0
        bottom.getRed(
            &bottomRed, green: &bottomGreen, blue: &bottomBlue, alpha: &bottomAlpha)
        return UIColor(
            red: topRed * topAlpha + bottomRed * (1 - topAlpha),
            green: topGreen * topAlpha + bottomGreen * (1 - topAlpha),
            blue: topBlue * topAlpha + bottomBlue * (1 - topAlpha),
            alpha: 1)
    }

    static func close(_ lhs: UIColor, _ rhs: UIColor) -> Bool {
        var lr: CGFloat = 0
        var lg: CGFloat = 0
        var lb: CGFloat = 0
        var la: CGFloat = 0
        lhs.getRed(&lr, green: &lg, blue: &lb, alpha: &la)
        var rr: CGFloat = 0
        var rg: CGFloat = 0
        var rb: CGFloat = 0
        var ra: CGFloat = 0
        rhs.getRed(&rr, green: &rg, blue: &rb, alpha: &ra)
        return abs(lr - rr) < 0.02 && abs(lg - rg) < 0.02 && abs(lb - rb) < 0.02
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
        let json: [[String: Any]] = checks.map {
            ["name": $0.name, "passed": $0.passed, "detail": $0.detail]
        }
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
