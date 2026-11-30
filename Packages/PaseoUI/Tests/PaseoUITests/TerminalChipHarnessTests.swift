import Foundation
import PaseoProtocol
import QuartzCore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// A measurement, not a pass/fail test: it hosts the terminal chip strip at several Dynamic Type
/// sizes, switches the selection, and writes to `report.md` / `report.json` whether the selected
/// tab's text is drawn on whole pixels with no transform or rasterisation, and how sharp its edges
/// are next to the unselected chips. It fails only when the harness itself cannot run.
///
/// The current branch draws the selected chip's capsule with `matchedGeometryEffect`; main before
/// the change drew it as Liquid Glass. Both harness copies are measured beside a plain per-chip
/// capsule in the same run, so the report shows which selection background softens the label.
@MainActor
final class TerminalChipHarnessTests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    private struct Row {
        let scenario: String
        let size: String
        let phase: String
        let chip: String
        let role: String
        let chipFrame: CGRect
        let textRect: CGRect
        let scale: Double
        let xPx: Double
        let yPx: Double
        let xFrac: Double
        let yFrac: Double
        let contentLayers: Int
        let glassLayers: Int
        let nonIdentity: Int
        let rasterized: Int
        let lowOpacity: Int
        let contentsScale: Double
        let contrast: Double
        let p99Grad: Double
        let maxGrad: Double
        let sharpFraction: Double
        let inkColumns: Int
        let scrollOffset: Double
        let visibleFraction: Double
    }

    private struct Facts {
        var content = 0
        var glass = 0
        var nonIdentity = 0
        var rasterized = 0
        var lowOpacity = 0
        var contentsScale = 0.0
    }

    private struct Gradient {
        let contrast: Double
        let p99: Double
        let max: Double
        let sharpFraction: Double
        let inkColumns: Int
    }

    private static let screen = CGRect(x: 0, y: 0, width: 393, height: 852)
    private static let sizes: [(name: String, size: DynamicTypeSize)] = [
        ("xSmall", .xSmall),
        ("medium", .medium),
        ("large", .large),
        ("xLarge", .xLarge),
        ("xxxLarge", .xxxLarge),
        ("accessibility1", .accessibility1),
        ("accessibility3", .accessibility3),
        ("accessibility5", .accessibility5),
    ]
    /// Identical labels, so an edge metric can compare selected and unselected glyphs directly.
    private static let terminals = (0..<4).map { TerminalInfo(id: "t\($0)", name: "terminal") }
    private static let scenarios: [HarnessChipScenario] = [
        HarnessChipScenario(style: .bar, animated: true),
        HarnessChipScenario(style: .production, animated: false),
        HarnessChipScenario(style: .glass, animated: true),
        HarnessChipScenario(style: .matchedGeometry, animated: true),
        HarnessChipScenario(style: .matchedGeometry, animated: false),
        HarnessChipScenario(style: .staticCapsule, animated: true),
        HarnessChipScenario(style: .staticCapsule, animated: false),
    ]

    // MARK: Test

    func testTerminalChipText() async throws {
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("terminal-chip-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        var rows: [Row] = []
        for scenario in Self.scenarios {
            for (name, size) in Self.sizes {
                rows += try await measure(scenario: scenario, sizeName: name, size: size)
            }
        }
        guard !rows.isEmpty else {
            throw HarnessError(description: "the chip strip never laid out")
        }

        let device = UIDevice.current
        let note =
            "Simulator \(device.model) iOS \(device.systemVersion), window "
            + "\(Int(Self.screen.width))x\(Int(Self.screen.height)), 4 chips all named \"terminal\", "
            + "chip strip at Dynamic Type sizes large/xxxLarge/accessibility1, dark scheme. "
            + "The selected chip starts at t0 and switches to t1; every chip is measured after "
            + "each phase settles. The real TerminalChip is the production scenario."
        let markdown = Self.markdown(rows: rows, note: note)
        try markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report.md"), atomically: true,
            encoding: .utf8)
        let jsonURL = URL(fileURLWithPath: outDirectory).appendingPathComponent("report.json")
        try JSONSerialization.data(withJSONObject: Self.json(rows: rows, note: note),
                                   options: [.prettyPrinted, .sortedKeys]).write(to: jsonURL)

        print(markdown)
        let attachment = XCTAttachment(string: markdown)
        attachment.name = "report.md"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: One scenario

    private func measure(
        scenario: HarnessChipScenario, sizeName: String, size: DynamicTypeSize
    ) async throws -> [Row] {
        HarnessChipProbe.frames = [:]
        TerminalChipProbe.frames = [:]
        // Only the bar scenario needs the production chip's probe; the strip wraps the chip and
        // records its own frame, so its rendering carries no extra observer.
        TerminalChipProbe.active = scenario.style == .bar
        let host = UIHostingController(
            rootView: HarnessTerminalChipHost(
                terminals: Self.terminals, scenario: scenario,
                initialSelectedId: Self.terminals[0].id, size: size))
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        {
            window = UIWindow(windowScene: scene)
            window.frame = Self.screen
        } else {
            window = UIWindow(frame: Self.screen)
        }
        window.traitOverrides.userInterfaceStyle = .dark
        window.traitOverrides[ThemeChoiceTrait.self] = .dark
        window.backgroundColor = UIColor(Palette.panel)
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        try await Task.sleep(for: .milliseconds(900))
        // The rail's layout is fixed per host; only its content offset moves. Snapshot each chip
        // at offset zero and translate it by the measured offset in later phases, so a scrolling
        // rail's frames cannot go stale.
        let barFrames = scenario.style == .bar ? TerminalChipProbe.frames : nil
        var rows = try measureNow(
            window: window, scenario: scenario, sizeName: sizeName, phase: "initial",
            selectedId: Self.terminals[0].id, barFrames: barFrames)

        // The same live switch a tap makes: a notification changes the state in the tree, so the
        // bar's `.onChange` runs its scroll. Measure while it moves, then after it settles.
        NotificationCenter.default.post(
            name: .harnessSelectTerminal, object: nil,
            userInfo: ["id": Self.terminals[1].id])
        try await Task.sleep(for: .milliseconds(350))
        rows += try measureNow(
            window: window, scenario: scenario, sizeName: sizeName, phase: "switching",
            selectedId: Self.terminals[1].id, barFrames: barFrames)
        try await Task.sleep(for: .milliseconds(1300))
        rows += try measureNow(
            window: window, scenario: scenario, sizeName: sizeName, phase: "settled",
            selectedId: Self.terminals[1].id, barFrames: barFrames)

        // The rail's own scroll: put the content offset a fraction of a pixel off the grid, then
        // on it, and measure the same chips. A fractional translation of the scrolled content
        // would soften the labels even though no layer carries a transform.
        if scenario.style == .bar, let scroll = Self.scrollView(window) {
            let maxX = Double(max(0, scroll.contentSize.width - scroll.bounds.width))
            if maxX > 8 {
                let alignedX = maxX.rounded(.down)
                let fractionalX = min(maxX, alignedX + 0.37)
                scroll.setContentOffset(CGPoint(x: fractionalX, y: 0), animated: false)
                try await Task.sleep(for: .milliseconds(300))
                rows += try measureNow(
                    window: window, scenario: scenario, sizeName: sizeName, phase: "fractional",
                    selectedId: Self.terminals[1].id, barFrames: barFrames)
                scroll.setContentOffset(CGPoint(x: alignedX, y: 0), animated: false)
                try await Task.sleep(for: .milliseconds(300))
                rows += try measureNow(
                    window: window, scenario: scenario, sizeName: sizeName, phase: "aligned",
                    selectedId: Self.terminals[1].id, barFrames: barFrames)
            }
        }

        window.isHidden = true
        window.rootViewController = nil
        try await Task.sleep(for: .milliseconds(200))
        return rows
    }

    private func measureNow(
        window: UIWindow, scenario: HarnessChipScenario, sizeName: String, phase: String,
        selectedId: String, barFrames: [String: CGRect]?
    ) throws -> [Row] {
        let frames = barFrames ?? HarnessChipProbe.frames
        let image = Self.render(window)
        let bitmap = image.flatMap(Self.bitmap)
        let scale = Double(image?.scale ?? 1)
        let scroll = Self.scrollView(window)
        let scrollOffset = scroll.map { Double($0.contentOffset.x) } ?? .nan
        let viewport = Self.viewport(window, scroll: scroll)
        var rows: [Row] = []
        for terminal in Self.terminals {
            guard let base = frames[terminal.id] else { continue }
            // The rail's chips keep their layout; the content offset moves them on screen.
            let offset = scenario.style == .bar && scrollOffset.isFinite ? scrollOffset : 0
            let chipFrame = base.offsetBy(dx: -CGFloat(offset), dy: 0)
            let textRect = Self.textRect(chipFrame)
            let gradient = bitmap.flatMap { Self.gradient($0, rect: textRect) }
            let facts = Self.layerFacts(in: chipFrame, window: window)
            let xPx = Double(chipFrame.minX) * scale
            let yPx = Double(chipFrame.minY) * scale
            rows.append(
                Row(
                    scenario: scenario.name, size: sizeName, phase: phase, chip: terminal.id,
                    role: terminal.id == selectedId ? "selected" : "other",
                    chipFrame: chipFrame, textRect: textRect, scale: scale, xPx: xPx, yPx: yPx,
                    xFrac: xPx - xPx.rounded(), yFrac: yPx - yPx.rounded(),
                    contentLayers: facts.content, glassLayers: facts.glass,
                    nonIdentity: facts.nonIdentity, rasterized: facts.rasterized,
                    lowOpacity: facts.lowOpacity, contentsScale: facts.contentsScale,
                    contrast: gradient?.contrast ?? Double.nan,
                    p99Grad: gradient?.p99 ?? Double.nan,
                    maxGrad: gradient?.max ?? Double.nan,
                    sharpFraction: gradient?.sharpFraction ?? Double.nan,
                    inkColumns: gradient?.inkColumns ?? 0, scrollOffset: scrollOffset,
                    visibleFraction: Self.visibleFraction(textRect, viewport: viewport)))
        }
        guard !rows.isEmpty else {
            throw HarnessError(description: "no chip frames reported in \(scenario.name)/\(sizeName)")
        }
        return rows
    }

    /// The rail's scroll view, if any. The chip bar always has one; the plain strips do not.
    private static func scrollView(_ window: UIWindow) -> UIScrollView? {
        func find(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            for subview in view.subviews {
                if let found = find(subview) { return found }
            }
            return nil
        }
        guard let root = window.rootViewController?.view else { return nil }
        return find(root)
    }

    /// The rect the rail can actually show: its scrolling viewport, or the window for a strip.
    private static func viewport(_ window: UIWindow, scroll: UIScrollView?) -> CGRect {
        guard let scroll else { return window.bounds }
        return scroll.convert(scroll.bounds, to: window)
    }

    private static func visibleFraction(_ rect: CGRect, viewport: CGRect) -> Double {
        let area = rect.width * rect.height
        guard area > 0 else { return 0 }
        let shown = rect.intersection(viewport)
        guard !shown.isNull, !shown.isEmpty else { return 0 }
        return Double((shown.width * shown.height) / area)
    }

    // MARK: Geometry

    /// The label's rect inside the chip: past the 12 pt padding and the 8 pt dot, to the trailing
    /// padding, and across the chip's visual height (the 4 pt vertical padding is the hit frame's
    /// overhang). It follows the text as Dynamic Type grows the chip. The same for every chip
    /// because every name is the same length.
    private static func textRect(_ chip: CGRect) -> CGRect {
        let leading = chip.minX + Space.md + 8 + Space.sm
        let trailing = chip.maxX - Space.md
        let inset = (TerminalChrome.hit - TerminalChrome.chipVisualHeight) / 2
        let top = chip.minY + inset
        let bottom = chip.maxY - inset
        return CGRect(x: leading, y: top, width: max(0, trailing - leading),
                      height: max(0, bottom - top))
    }

    private static func layerFacts(in chip: CGRect, window: UIWindow) -> Facts {
        var facts = Facts()
        let outer = chip.insetBy(dx: -1, dy: -1)
        let root = window.layer
        func visit(_ layer: CALayer) {
            let frame = layer.convert(layer.bounds, to: root)
            if frame.width > 0, frame.height > 0, outer.contains(frame) {
                let kind = String(describing: type(of: layer))
                if kind.localizedCaseInsensitiveContains("backdrop") { facts.glass += 1 }
                if layer.contents != nil {
                    facts.content += 1
                    facts.contentsScale = max(facts.contentsScale, Double(layer.contentsScale))
                }
                if !CATransform3DIsIdentity(layer.transform) { facts.nonIdentity += 1 }
                if layer.shouldRasterize { facts.rasterized += 1 }
                if layer.opacity < 0.99 { facts.lowOpacity += 1 }
            }
            for sublayer in layer.sublayers ?? [] { visit(sublayer) }
        }
        for sublayer in root.sublayers ?? [] { visit(sublayer) }
        return facts
    }

    // MARK: Pixels

    private struct Bitmap {
        let width: Int
        let height: Int
        let scale: Double
        let data: [UInt8]

        func luminance(x: Int, y: Int) -> Double {
            guard x >= 0, y >= 0, x < width, y < height else { return 0 }
            let index = (y * width + x) * 4
            let r = Double(data[index]) / 255
            let g = Double(data[index + 1]) / 255
            let b = Double(data[index + 2]) / 255
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
    }

    private static func displayScale(_ window: UIWindow) -> CGFloat {
        let trait = window.traitCollection.displayScale
        if trait > 0 { return trait }
        let screen = window.screen.scale
        return screen > 0 ? screen : 3
    }

    private static func render(_ window: UIWindow) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = displayScale(window)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        return renderer.image { context in
            let drew = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            if !drew { window.layer.render(in: context.cgContext) }
        }
    }

    private static func bitmap(_ image: UIImage) -> Bitmap? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard
                let context = CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .none
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        return Bitmap(width: width, height: height, scale: Double(image.scale), data: data)
    }

    /// The 99th-percentile horizontal gradient over the text rect, normalised by the rect's
    /// contrast, so a crisp glyph edge is about 1 and a softened one is smaller. Identical ink and
    /// glyphs across scenarios make the numbers directly comparable.
    private static func gradient(_ bitmap: Bitmap, rect: CGRect) -> Gradient? {
        let scale = bitmap.scale
        let x0 = max(0, Int((Double(rect.minX) * scale).rounded(.down)))
        let y0 = max(0, Int((Double(rect.minY) * scale).rounded(.down)))
        let x1 = min(bitmap.width, Int((Double(rect.maxX) * scale).rounded(.up)))
        let y1 = min(bitmap.height, Int((Double(rect.maxY) * scale).rounded(.up)))
        guard x1 - x0 > 4, y1 - y0 > 4 else { return nil }

        var values: [Double] = []
        values.reserveCapacity((x1 - x0) * (y1 - y0))
        for y in y0..<y1 {
            for x in x0..<x1 { values.append(bitmap.luminance(x: x, y: y)) }
        }
        let sorted = values.sorted()
        let lo = sorted[Int(Double(sorted.count - 1) * 0.02)]
        let hi = sorted[Int(Double(sorted.count - 1) * 0.98)]
        let contrast = hi - lo
        guard contrast > 0.05 else {
            return Gradient(contrast: contrast, p99: .nan, max: .nan, sharpFraction: .nan,
                            inkColumns: 0)
        }

        var gradients: [Double] = []
        gradients.reserveCapacity((x1 - x0 - 1) * (y1 - y0))
        var sharp = 0
        var inkedColumns: Set<Int> = []
        for y in y0..<y1 {
            for x in x0..<(x1 - 1) {
                let left = bitmap.luminance(x: x, y: y)
                let right = bitmap.luminance(x: x + 1, y: y)
                let value = abs(right - left) / contrast
                gradients.append(value)
                if value > 0.5 { sharp += 1 }
                if right > lo + contrast * 0.5 || left > lo + contrast * 0.5 {
                    inkedColumns.insert(x)
                }
            }
        }
        guard !gradients.isEmpty else { return nil }
        gradients.sort()
        let p99 = gradients[Int(Double(gradients.count - 1) * 0.99)]
        let maximum = gradients[gradients.count - 1]
        return Gradient(
            contrast: contrast, p99: p99, max: maximum,
            sharpFraction: Double(sharp) / Double(gradients.count),
            inkColumns: inkedColumns.count)
    }

    // MARK: Report

    private static func f(_ value: Double) -> String {
        value.isFinite ? String(format: "%.2f", value) : "n/a"
    }

    private static func rect(_ value: CGRect) -> String {
        String(format: "%.1f,%.1f %.1fx%.1f", value.minX, value.minY, value.width, value.height)
    }

    private static func markdown(rows: [Row], note: String) -> String {
        var out = "# Terminal chip text harness report\n\n\(note)\n\n"
        out +=
            "`x/y px frac` is the chip's origin in device pixels at the window's display scale and "
            + "its fractional part: 0 means the layer starts on a whole pixel. `content` counts "
            + "drawn layers inside the chip, `glass` counts backdrop layers, `xform` counts "
            + "non-identity transforms, `raster` counts `shouldRasterize`, `opacity` counts layers "
            + "below 1. `p99 grad` is the 99th-percentile horizontal gradient over the label, "
            + "normalised by the label's contrast (a crisp edge is about 1).\n\n"
        let columns = [
            "scenario", "size", "phase", "chip", "role", "chip frame", "x px", "y px", "x frac",
            "y frac", "content", "glass", "xform", "raster", "opacity", "contentsScale", "contrast",
            "p99 grad", "max grad", "sharp %", "ink cols", "scroll x", "visible",
        ]
        out += "| " + columns.joined(separator: " | ") + " |\n"
        out += "|" + Array(repeating: "---", count: columns.count).joined(separator: "|") + "|\n"
        for row in rows {
            let cells = [
                row.scenario, row.size, row.phase, row.chip, row.role, rect(row.chipFrame),
                f(row.xPx), f(row.yPx), f(row.xFrac), f(row.yFrac), "\(row.contentLayers)",
                "\(row.glassLayers)", "\(row.nonIdentity)", "\(row.rasterized)", "\(row.lowOpacity)",
                f(row.contentsScale), f(row.contrast), f(row.p99Grad), f(row.maxGrad),
                f(row.sharpFraction), "\(row.inkColumns)", f(row.scrollOffset),
                f(row.visibleFraction),
            ]
            out += "| " + cells.joined(separator: " | ") + " |\n"
        }

        out += "\n## Selected against the other chips, and the static capsule\n\n"
        out +=
            "Same glyphs and ink, so `selected p99` against `static selected p99` isolates the "
            + "selection background. A ratio under 0.9 means the selected label's edges are softer "
            + "than the plain capsule's.\n\n"
        out += "| scenario | size | phase | selected p99 | other p99 | selected/other | static selected p99 | selected/static |\n"
        out += "|---|---|---|---|---|---|---|---|\n"
        for row in rows where row.role == "selected" && row.visibleFraction >= 0.98 {
            let others = rows.filter {
                $0.scenario == row.scenario && $0.size == row.size && $0.phase == row.phase
                    && $0.role == "other" && $0.p99Grad.isFinite && $0.visibleFraction >= 0.98
            }
            let other = others.map(\.p99Grad).reduce(0, +) / Double(max(1, others.count))
            let staticRow = rows.first {
                $0.scenario == "staticCapsule-animated" && $0.size == row.size
                    && $0.phase == row.phase && $0.role == "selected" && $0.p99Grad.isFinite
            }
            let staticP99 = staticRow?.p99Grad ?? .nan
            let selectedOther = other > 0 ? row.p99Grad / other : .nan
            let selectedStatic = staticP99.isFinite ? row.p99Grad / staticP99 : .nan
            out +=
                "| \(row.scenario) | \(row.size) | \(row.phase) | \(f(row.p99Grad)) | \(f(other)) | "
                + "\(f(selectedOther)) | \(f(staticP99)) | \(f(selectedStatic)) |\n"
        }

        out += "\n## Rail offset: fractional against aligned\n\n"
        out +=
            "The same selected chip with the rail's content offset 0.37 pt off the pixel grid and "
            + "on it. A ratio under 0.9 means a fractional rail translation softens the label.\n\n"
        out += "| size | fractional p99 | aligned p99 | ratio | fractional offset px | aligned offset px |\n"
        out += "|---|---|---|---|---|---|\n"
        for row in rows where row.phase == "fractional" && row.role == "selected"
            && row.p99Grad.isFinite && row.visibleFraction >= 0.98
        {
            let aligned = rows.first {
                $0.scenario == row.scenario && $0.size == row.size && $0.phase == "aligned"
                    && $0.role == "selected" && $0.visibleFraction >= 0.98
            }
            let alignedP99 = aligned?.p99Grad ?? .nan
            let ratio = alignedP99.isFinite ? row.p99Grad / alignedP99 : .nan
            out +=
                "| \(row.size) | \(f(row.p99Grad)) | \(f(alignedP99)) | \(f(ratio)) | "
                + "\(f(row.scrollOffset * row.scale)) | "
                + "\(aligned.map { f($0.scrollOffset * $0.scale) } ?? "n/a") |\n"
        }

        let clipped = rows.filter { $0.visibleFraction < 0.98 }
        let visibleSelected = rows.filter {
            $0.role == "selected" && $0.visibleFraction >= 0.98 && $0.p99Grad.isFinite
        }
        let soft = visibleSelected.filter { $0.p99Grad < 0.45 }
        let textSeen = rows.filter { $0.inkColumns > 2 }
        out += "\n## Verdict\n\n"
        out +=
            "- \(clipped.count) of \(rows.count) label rects are clipped by the rail/window "
            + "(visible < 98 %); they are excluded from the sharpness verdict.\n"
        if textSeen.isEmpty {
            out += "- the pixel capture did not show text; the sharpness numbers are unavailable.\n"
        } else if visibleSelected.isEmpty {
            out += "- no fully visible selected label was measured.\n"
        } else if soft.isEmpty {
            out +=
                "- every fully visible selected label has a p99 normalised gradient of at least "
                + "0.45: crisp (\(visibleSelected.count) samples).\n"
        } else {
            out +=
                "- \(soft.count) fully visible selected label(s) fall below 0.45: "
                + soft.map { "\($0.scenario)/\($0.size)/\($0.phase)" }.joined(separator: ", ")
                + ".\n"
        }
        let transformed = visibleSelected.filter { $0.nonIdentity > 0 || $0.rasterized > 0 }
        if transformed.isEmpty {
            out += "- no fully visible selected chip carries a transform or rasterisation.\n"
        } else {
            out +=
                "- selected chips transformed or rasterised: "
                + transformed.map {
                    "\($0.scenario)/\($0.size) xform=\($0.nonIdentity) raster=\($0.rasterized)"
                }.joined(separator: "; ") + ".\n"
        }
        let offGrid = rows.filter {
            $0.scenario == "bar" && $0.scrollOffset.isFinite
                && (($0.scrollOffset * $0.scale) - ($0.scrollOffset * $0.scale).rounded()).magnitude
                    > 0.01
        }
        if offGrid.isEmpty {
            out += "- the rail's content offset lands on a whole pixel in every bar sample.\n"
        } else {
            out +=
                "- the rail's content offset is off the pixel grid in "
                + Set(offGrid.map { "\($0.size)/\($0.phase)" }).sorted().joined(separator: ", ")
                + ".\n"
        }
        let glass = rows.filter { $0.glassLayers > 0 }
        if glass.isEmpty {
            out += "- no backdrop (glass) layer remains in any chip.\n"
        } else {
            out +=
                "- glass remains in: "
                + Set(glass.map { "\($0.scenario)/\($0.size)" }).sorted().joined(separator: ", ")
                + ".\n"
        }
        return out
    }

    private static func number(_ value: Double) -> Any {
        value.isFinite ? value : NSNull()
    }

    private static func json(rows: [Row], note: String) -> [String: Any] {
        let encoded: [[String: Any]] = rows.map { row in
            [
                "scenario": row.scenario, "size": row.size, "phase": row.phase, "chip": row.chip,
                "role": row.role,
                "chipFrame": [row.chipFrame.minX, row.chipFrame.minY, row.chipFrame.width,
                              row.chipFrame.height],
                "textRect": [row.textRect.minX, row.textRect.minY, row.textRect.width,
                             row.textRect.height],
                "scale": row.scale, "xPx": number(row.xPx), "yPx": number(row.yPx),
                "xFrac": number(row.xFrac), "yFrac": number(row.yFrac),
                "contentLayers": row.contentLayers, "glassLayers": row.glassLayers,
                "nonIdentity": row.nonIdentity, "rasterized": row.rasterized,
                "lowOpacity": row.lowOpacity, "contentsScale": number(row.contentsScale),
                "contrast": number(row.contrast), "p99Grad": number(row.p99Grad),
                "maxGrad": number(row.maxGrad), "sharpFraction": number(row.sharpFraction),
                "inkColumns": row.inkColumns, "scrollOffset": number(row.scrollOffset),
                "visibleFraction": number(row.visibleFraction),
            ]
        }
        return ["note": note, "rows": encoded]
    }
}

// MARK: - Host

extension Notification.Name {
    /// The harness asks the hosted strip to choose a terminal, the way a tap would.
    static let harnessSelectTerminal = Notification.Name("harness.selectTerminal")
}

struct HarnessTerminalChipHost: View {
    let terminals: [TerminalInfo]
    let scenario: HarnessChipScenario
    let size: DynamicTypeSize

    @State private var selectedId: String

    init(
        terminals: [TerminalInfo], scenario: HarnessChipScenario, initialSelectedId: String,
        size: DynamicTypeSize
    ) {
        self.terminals = terminals
        self.scenario = scenario
        self.size = size
        self._selectedId = State(initialValue: initialSelectedId)
    }

    var body: some View {
        HarnessTerminalChipScreen(
            terminals: terminals, scenario: scenario, selectedId: selectedId)
            .dynamicTypeSize(size)
            // A real in-tree selection change (not a new root value), so the bar's
            // `.onChange(of: selectedId)` runs its scroll exactly as a tap does.
            .onReceive(NotificationCenter.default.publisher(for: .harnessSelectTerminal)) { note in
                guard let id = note.userInfo?["id"] as? String else { return }
                withAnimation { selectedId = id }
            }
    }
}
