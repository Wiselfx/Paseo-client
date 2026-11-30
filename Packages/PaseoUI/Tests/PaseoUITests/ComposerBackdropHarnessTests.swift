import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import QuartzCore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// A measurement, not a pass/fail test: it renders the real chat with the real composer at the
/// bottom of a long transcript, in light, dark and Pure black, and writes numbers to `report.md`
/// and `report.json` in `HARNESS_OUT`. It fails only when the harness itself cannot run.
///
/// For each colour variant and each backdrop implementation it reports:
/// - the chrome's top in window points (the transcript's bottom inset top),
/// - the top of the backdrop's fade,
/// - the bottom of the last drawn transcript content,
/// - how much readable text the fade covers (`textUnderFade`), and
/// - the rendered colour (or the topmost layer colour when the test host cannot capture pixels)
///   sampled inside the band above the composer card, next to the canvas above it.
///
/// The transcript is not scrolled, so drawn motion is 0 by construction: this measures the
/// resting bottom-of-transcript frame the user reads.
@MainActor
final class ComposerBackdropHarnessTests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    private struct Variant {
        let name: String
        let style: UIUserInterfaceStyle
        let pureBlack: Bool
        let theme: ClaudeAppearance
    }

    private struct Row {
        let variant: String
        let backdrop: String
        let chromeTop: Double
        let chromeHeight: Double
        let fadeTop: Double
        let fadeAboveChrome: Double
        let lastContentBottom: Double
        let lastContentItem: String
        let lastContentVsChrome: Double
        let textUnderFade: Double
        let pixelsCaptured: Bool
        let band: String
        let bandLuminance: Double
        let sideBand: String
        let sideBandLuminance: Double
        let canvas: String
        let canvasLuminance: Double
        let bandLayers: String
        let windowBottomHaze: String
        let scrollBandMean: Double
        let scrollBandMax: Double
        let textInBand: Bool
    }

    private static let screen = CGRect(x: 0, y: 0, width: 393, height: 852)
    private static let topBar: CGFloat = 48
    private static let variants: [Variant] = [
        Variant(name: "light", style: .light, pureBlack: false, theme: .light),
        Variant(name: "dark", style: .dark, pureBlack: false, theme: .dark),
        Variant(name: "pureblack", style: .dark, pureBlack: true, theme: .pureBlack),
    ]

    private var notes: [String] = []

    // MARK: Test

    func testComposerBackdrop() async throws {
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("composer-backdrop-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        let turnCount = 40
        let client = SyntheticDaemonClient(page: try SyntheticHistory.page(turns: turnCount))
        let session = HostSession(client: client)
        let store = session.conversation(for: SyntheticHistory.agentId)
        var waited = 0
        while store.phase != .ready && waited < 500 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        guard store.phase == .ready else {
            throw HarnessError(description: "store never became ready: \(store.phase)")
        }
        guard store.turns.count == turnCount else {
            throw HarnessError(description: "expected \(turnCount) turns, built \(store.turns.count)")
        }
        let controller = ChatController(session: session, store: store)

        var rows: [Row] = []
        for variant in Self.variants {
            for backdrop in HarnessComposerBackdrop.allCases {
                rows.append(
                    try await measure(
                        variant: variant, backdrop: backdrop, store: store, controller: controller))
            }
        }

        let device = UIDevice.current
        let note =
            "Simulator \(device.model) iOS \(device.systemVersion), window "
            + "\(Int(Self.screen.width))x\(Int(Self.screen.height)), \(turnCount) synthetic turns, "
            + "top bar \(Int(Self.topBar)) pt. Notes: " + notes.joined(separator: "; ") + "."
        let markdown = Self.markdown(rows: rows, note: note)
        let json = Self.json(rows: rows, note: note)
        try markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report.md"), atomically: true,
            encoding: .utf8)
        let jsonURL = URL(fileURLWithPath: outDirectory).appendingPathComponent("report.json")
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
            .write(to: jsonURL)

        print(markdown)
        let attachment = XCTAttachment(string: markdown)
        attachment.name = "report.md"
        attachment.lifetime = .keepAlways
        add(attachment)
        withExtendedLifetime(session) {}
    }

    // MARK: Measure one variant

    private func measure(
        variant: Variant, backdrop: HarnessComposerBackdrop, store: ConversationStore,
        controller: ChatController
    ) async throws -> Row {
        controller.isFollowing = true
        HarnessComposerProbe.chromeFrame = nil
        let root = HarnessComposerChatScreen(
            store: store, controller: controller, topBar: Self.topBar, backdrop: backdrop)
        let host = UIHostingController(rootView: root)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        {
            window = UIWindow(windowScene: scene)
            window.frame = Self.screen
        } else {
            window = UIWindow(frame: Self.screen)
        }
        window.traitOverrides.userInterfaceStyle = variant.style
        window.traitOverrides[PureBlackTrait.self] = variant.pureBlack
        window.traitOverrides[ThemeChoiceTrait.self] = variant.theme
        window.backgroundColor = UIColor(Palette.background)
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        var found: TranscriptCollectionView?
        var tries = 0
        while found == nil && tries < 500 {
            found = Self.findCollectionView(in: window)
            if found == nil {
                try await Task.sleep(for: .milliseconds(10))
                tries += 1
            }
        }
        guard let collectionView = found, let engine = collectionView.engine else {
            throw HarnessError(description: "the transcript's collection view never appeared")
        }
        let expected = store.turns.count + 1
        tries = 0
        while engine.items.count < expected && tries < 500 {
            try await Task.sleep(for: .milliseconds(20))
            tries += 1
        }
        guard engine.items.count == expected else {
            throw HarnessError(description: "engine has \(engine.items.count) items, expected \(expected)")
        }
        try await Task.sleep(for: .seconds(1))
        for _ in 0..<2 {
            collectionView.contentOffset = CGPoint(x: 0, y: engine.maxOffsetY)
            try await Task.sleep(for: .milliseconds(600))
        }
        engine.scrollViewDidEndDragging(collectionView, willDecelerate: false)
        try await Task.sleep(for: .milliseconds(400))

        guard let chrome = HarnessComposerProbe.chromeFrame else {
            throw HarnessError(description: "the chrome never reported its frame")
        }
        notes.append(
            "\(variant.name)/\(backdrop.rawValue): chrome \(Self.f(Double(chrome.minY))) height \(Self.f(Double(chrome.height))), "
            + "offset \(Self.f(Double(collectionView.contentOffset.y))) max \(Self.f(Double(engine.maxOffsetY))), "
            + "inset bottom \(Self.f(Double(collectionView.contentInset.bottom)))")

        let last = Self.lastDrawnContent(in: collectionView, engine: engine)
        let fadeTop = chrome.minY - (backdrop == .lead28 ? 28 : 0)

        let image = Self.render(window)
        let pixelsCaptured = image.map { Self.hasVisiblePixels($0, at: CGPoint(x: 196, y: chrome.minY - 40)) } ?? false
        let bandPoint = CGPoint(x: Self.screen.midX, y: chrome.minY + 6)
        let band = image.flatMap { Self.rgba(of: $0, at: bandPoint) }
        let bandLayers = Self.layerColors(at: bandPoint, in: window)
        // The 8 pt margin beside the card is backdrop at high mask alpha: the clearest read of the
        // colour the user sees around the composer.
        let sidePoint = CGPoint(x: 4, y: chrome.minY + chrome.height * 0.75)
        let sideBand = image.flatMap { Self.rgba(of: $0, at: sidePoint) }
        let canvasPoint = CGPoint(x: Self.screen.midX, y: max(chrome.minY - 24, 60))
        let canvas = image.flatMap { Self.rgba(of: $0, at: canvasPoint) }
        let bottomHazePoint = CGPoint(x: Self.screen.midX, y: Self.screen.height - 6)
        let bottomHaze = image.flatMap { Self.rgba(of: $0, at: bottomHazePoint) }

        // Scroll the transcript up so its last line sits inside the band, then measure the band's
        // brightness: this is the "haze over the transcript" the user sees, which the resting
        // frame (no text under the band) cannot show. The delegate call marks a finger, so the
        // engine does not pin the end back while we sample.
        engine.scrollViewWillBeginDragging(collectionView)
        collectionView.contentOffset = CGPoint(
            x: 0, y: max(engine.minOffsetY, engine.maxOffsetY - 60))
        try await Task.sleep(for: .milliseconds(500))
        notes.append(
            "\(variant.name)/\(backdrop.rawValue): sampled at offset "
                + "\(Self.f(Double(collectionView.contentOffset.y))) (max "
                + "\(Self.f(Double(engine.maxOffsetY))))")
        let bandY0 = chrome.minY + 12
        let bandY1 = chrome.minY + 44
        let scrollStats = Self.render(window).flatMap {
            Self.bandStats(
                $0, x0: 16, x1: Self.screen.width - 16, y0: bandY0, y1: bandY1)
        }
        let textInBand = Self.contentIntersectsBand(
            in: collectionView, engine: engine, top: bandY0, bottom: bandY1)
        engine.scrollViewDidEndDragging(collectionView, willDecelerate: false)

        let contentBottom = last?.bottom ?? -Double.infinity
        let row = Row(
            variant: variant.name,
            backdrop: backdrop.rawValue,
            chromeTop: Double(chrome.minY),
            chromeHeight: Double(chrome.height),
            fadeTop: Double(fadeTop),
            fadeAboveChrome: max(0, Double(chrome.minY - fadeTop)),
            lastContentBottom: contentBottom.isFinite ? contentBottom : Double.nan,
            lastContentItem: last?.item ?? "none",
            lastContentVsChrome: contentBottom.isFinite
                ? contentBottom - Double(chrome.minY) : Double.nan,
            textUnderFade: contentBottom.isFinite
                ? max(0, contentBottom - Double(fadeTop)) : Double.nan,
            pixelsCaptured: pixelsCaptured,
            band: band.map { Self.hex($0) } ?? "unavailable",
            bandLuminance: band.map { Self.luminance($0) } ?? Double.nan,
            sideBand: sideBand.map { Self.hex($0) } ?? "unavailable",
            sideBandLuminance: sideBand.map { Self.luminance($0) } ?? Double.nan,
            canvas: canvas.map { Self.hex($0) } ?? "unavailable",
            canvasLuminance: canvas.map { Self.luminance($0) } ?? Double.nan,
            bandLayers: bandLayers,
            windowBottomHaze: bottomHaze.map { Self.hex($0) } ?? "unavailable",
            scrollBandMean: scrollStats?.mean ?? Double.nan,
            scrollBandMax: scrollStats?.max ?? Double.nan,
            textInBand: textInBand)

        window.isHidden = true
        window.rootViewController = nil
        try await Task.sleep(for: .milliseconds(200))
        return row
    }

    // MARK: Layout reads

    private static func findCollectionView(in view: UIView) -> TranscriptCollectionView? {
        if let collectionView = view as? TranscriptCollectionView { return collectionView }
        for subview in view.subviews {
            if let found = findCollectionView(in: subview) { return found }
        }
        return nil
    }

    /// The bottom-most drawn layer of any on-screen cell, in window coordinates: the last pixel of
    /// readable transcript content above the composer.
    private static func lastDrawnContent(
        in collectionView: UICollectionView, engine: TranscriptEngine
    ) -> (bottom: Double, item: String)? {
        let overscan = Double(TranscriptContainerView.overscan)
        let offset = Double(collectionView.contentOffset.y)
        var best: (bottom: Double, item: String)?
        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell),
                engine.items.indices.contains(indexPath.item)
            else { continue }
            let windowY = Double(cell.frame.minY) - offset - overscan
            guard windowY + Double(cell.bounds.height) > 0, windowY < Double(screen.height) else {
                continue
            }
            guard let ink = drawnExtent(of: cell), let bottom = ink.bottom else { continue }
            let windowBottom = windowY + bottom
            if best == nil || windowBottom > (best?.bottom ?? -Double.infinity) {
                best = (windowBottom, String(describing: engine.items[indexPath.item]))
            }
        }
        return best
    }

    /// Whether any cell's drawn content crosses the band (in window coordinates).
    private static func contentIntersectsBand(
        in collectionView: UICollectionView, engine: TranscriptEngine, top: CGFloat, bottom: CGFloat
    ) -> Bool {
        let overscan = Double(TranscriptContainerView.overscan)
        let offset = Double(collectionView.contentOffset.y)
        for cell in collectionView.visibleCells {
            guard let ink = drawnExtent(of: cell), let inkTop = ink.top, let inkBottom = ink.bottom
            else { continue }
            let windowY = Double(cell.frame.minY) - offset - overscan
            let drawnTop = windowY + inkTop
            let drawnBottom = windowY + inkBottom
            if drawnTop < Double(bottom) && drawnBottom > Double(top) { return true }
        }
        return false
    }

    /// Mean and maximum luminance over a sampled rectangle (every 4 pt). A material that spreads
    /// light text raises both; a fade to the canvas pulls them down.
    private static func bandStats(
        _ image: UIImage, x0: CGFloat, x1: CGFloat, y0: CGFloat, y1: CGFloat
    ) -> (mean: Double, max: Double)? {
        var sum = 0.0
        var maximum = 0.0
        var count = 0
        var y = y0
        while y <= y1 {
            var x = x0
            while x <= x1 {
                if let color = rgba(of: image, at: CGPoint(x: x, y: y)) {
                    let value = luminance(color)
                    sum += value
                    maximum = max(maximum, value)
                    count += 1
                }
                x += 4
            }
            y += 4
        }
        guard count > 0 else { return nil }
        return (sum / Double(count), maximum)
    }

    /// The union of the drawn layers of a cell (text, shapes, images, UIKit content), in the cell's
    /// own space. Same method as `TranscriptHarnessTests.drawnExtent`: the layer tree, because the
    /// test host does not draw SwiftUI into a bitmap.
    private static func drawnExtent(of cell: UICollectionViewCell) -> (top: Double?, bottom: Double?)? {
        let root = cell.contentView.layer
        var top = Double.infinity
        var bottom = -Double.infinity
        func visit(_ layer: CALayer) {
            if layer.isHidden || layer.opacity < 0.01 { return }
            if let view = layer.delegate as? UIView,
                String(describing: type(of: view)).contains("ScrollIndicator")
            {
                return
            }
            let fills = layer.backgroundColor.map { $0.alpha > 0.01 } ?? false
            if layer.contents != nil || fills {
                let rect = layer.convert(layer.bounds, to: root)
                if rect.height > 0.5, rect.width > 0.5, rect.minY.isFinite, rect.maxY.isFinite {
                    top = min(top, Double(rect.minY))
                    bottom = max(bottom, Double(rect.maxY))
                }
            }
            for sublayer in layer.sublayers ?? [] { visit(sublayer) }
        }
        visit(root)
        guard top.isFinite, bottom.isFinite else { return nil }
        return (top, bottom)
    }

    // MARK: Colour

    /// A window snapshot at scale 1. `drawHierarchy` may report false in the test host; then the
    /// layer tree is rendered instead. The report says when pixels were unavailable and falls
    /// back to the topmost layer colour.
    private static func render(_ window: UIWindow) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        return renderer.image { context in
            let drew = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            if !drew {
                window.layer.render(in: context.cgContext)
            }
        }
    }

    private static func hasVisiblePixels(_ image: UIImage, at point: CGPoint) -> Bool {
        guard let rgba = rgba(of: image, at: point) else { return false }
        return rgba.a > 0.01
    }

    private static func rgba(of image: UIImage, at point: CGPoint) -> (r: Double, g: Double, b: Double, a: Double)? {
        guard let cg = image.cgImage else { return nil }
        let x = Int((point.x * image.scale).rounded(.down))
        let y = Int((point.y * image.scale).rounded(.down))
        guard x >= 0, y >= 0, x < cg.width, y < cg.height else { return nil }
        guard let crop = cg.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard
                let context = CGContext(
                    data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .none
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }
        return (
            Double(bytes[0]) / 255, Double(bytes[1]) / 255, Double(bytes[2]) / 255,
            Double(bytes[3]) / 255
        )
    }

    /// The topmost colour-bearing layers that contain the point, deepest first. SwiftUI draws
    /// shapes (the canvas fade, the material's tint) into `ColorShapeLayer`-like layers, so this
    /// reports the drawn backdrop colour even when the bitmap capture skips material filtering.
    private static func layerColors(at point: CGPoint, in window: UIWindow) -> String {
        var found: [(depth: Int, description: String)] = []
        func visit(_ layer: CALayer, depth: Int) {
            let frame = layer.convert(layer.bounds, to: window.layer)
            guard frame.contains(point) else { return }
            var description = String(describing: type(of: layer))
            if let background = layer.backgroundColor {
                description += " bg=" + hex(color: UIColor(cgColor: background))
            }
            if layer.mask != nil { description += " masked" }
            if let gradient = layer as? CAGradientLayer, let colors = gradient.colors {
                description += " gradient=\(colors.count)"
            }
            found.append((depth, description))
            for sublayer in layer.sublayers ?? [] { visit(sublayer, depth: depth + 1) }
        }
        visit(window.layer, depth: 0)
        return found.sorted { $0.depth > $1.depth }.prefix(6).map { $0.description }.joined(
            separator: " | ")
    }

    private static func hex(_ rgba: (r: Double, g: Double, b: Double, a: Double)) -> String {
        let r = Int((rgba.r * 255).rounded())
        let g = Int((rgba.g * 255).rounded())
        let b = Int((rgba.b * 255).rounded())
        return String(format: "#%02X%02X%02X a=%.2f", r, g, b, rgba.a)
    }

    private static func hex(color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else {
            var white: CGFloat = 0
            guard color.getWhite(&white, alpha: &a) else { return color.description }
            return String(format: "#%02X%02X%02X a=%.2f", Int(white * 255), Int(white * 255), Int(white * 255), a)
        }
        return String(format: "#%02X%02X%02X a=%.2f", Int(r * 255), Int(g * 255), Int(b * 255), a)
    }

    private static func luminance(_ rgba: (r: Double, g: Double, b: Double, a: Double)) -> Double {
        // Rec. 709 luma over the sampled colour only (alpha is reported separately); a bright
        // material haze shows up as a high number over a dark canvas.
        0.2126 * rgba.r + 0.7152 * rgba.g + 0.0722 * rgba.b
    }

    // MARK: Report

    private static func f(_ value: Double) -> String {
        value.isFinite ? String(format: "%.1f", value) : "n/a"
    }

    private static func markdown(rows: [Row], note: String) -> String {
        var out = "# Composer backdrop harness report\n\n\(note)\n\n"
        out +=
            "`chromeTop` is the top of the bottom chrome (tracks strip + composer) in window points: the "
            + "transcript's bottom inset. `fadeTop` is where the backdrop's fade begins; `textUnderFade` "
            + "is how much of the last drawn transcript content sits inside the fade (0 = fully legible). "
            + "`band` samples 6 pt below `chromeTop` (inside the band above the composer card); `canvas` "
            + "samples 24 pt above the chrome. Luminance is Rec. 709 over the sampled colour.\n\n"
        out += "| variant | backdrop | chromeTop | fadeTop | fadeAboveChrome | lastContentBottom | Δ content−chrome | textUnderFade | pixels | band | band L | side | side L | canvas | canvas L |\n"
        out += "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|\n"
        for row in rows {
            out +=
                "| \(row.variant) | \(row.backdrop) | \(f(row.chromeTop)) | \(f(row.fadeTop)) | "
                + "\(f(row.fadeAboveChrome)) | \(f(row.lastContentBottom)) | \(f(row.lastContentVsChrome)) | "
                + "\(f(row.textUnderFade)) | \(row.pixelsCaptured ? "yes" : "no") | \(row.band) | "
                + "\(f(row.bandLuminance)) | \(row.sideBand) | \(f(row.sideBandLuminance)) | "
                + "\(row.canvas) | \(f(row.canvasLuminance)) |\n"
        }
        out += "\n## Layer colours at the band sample (topmost first)\n\n"
        for row in rows {
            out += "- \(row.variant)/\(row.backdrop): \(row.bandLayers)\n"
        }
        out += "\n## Scrolled 60 pt: the band over the transcript's last line\n\n"
        out +=
            "`band mean L` / `band max L` are the luminance of the band 12 to 44 pt below `chromeTop` "
            + "after scrolling the content up so the last line sits under it; `text in band` says a "
            + "drawn glyph crossed it. A brighter max is the text lifted by the material.\n\n"
        out += "| variant | backdrop | band mean L | band max L | text in band |\n"
        out += "|---|---|---|---|---|\n"
        for row in rows {
            out +=
                "| \(row.variant) | \(row.backdrop) | \(f(row.scrollBandMean)) | "
                + "\(f(row.scrollBandMax)) | \(row.textInBand ? "yes" : "no") |\n"
        }
        out += "\n## Window bottom (home-indicator strip)\n\n"
        for row in rows {
            out += "- \(row.variant)/\(row.backdrop): \(row.windowBottomHaze)\n"
        }
        out += "\nLast drawn content item per run:\n\n"
        for row in rows {
            out += "- \(row.variant)/\(row.backdrop): \(row.lastContentItem)\n"
        }
        return out
    }

    /// JSON has no NaN; an unavailable number is `null` (the markdown says "n/a").
    private static func number(_ value: Double) -> Any {
        value.isFinite ? value : NSNull()
    }

    private static func json(rows: [Row], note: String) -> [String: Any] {
        let encoded: [[String: Any]] = rows.map { row in
            [
                "variant": row.variant, "backdrop": row.backdrop,
                "chromeTop": number(row.chromeTop), "chromeHeight": number(row.chromeHeight),
                "fadeTop": number(row.fadeTop), "fadeAboveChrome": number(row.fadeAboveChrome),
                "lastContentBottom": number(row.lastContentBottom),
                "lastContentItem": row.lastContentItem,
                "lastContentVsChrome": number(row.lastContentVsChrome),
                "textUnderFade": number(row.textUnderFade),
                "pixelsCaptured": row.pixelsCaptured, "band": row.band,
                "bandLuminance": number(row.bandLuminance), "sideBand": row.sideBand,
                "sideBandLuminance": number(row.sideBandLuminance), "canvas": row.canvas,
                "canvasLuminance": number(row.canvasLuminance), "bandLayers": row.bandLayers,
                "windowBottomHaze": row.windowBottomHaze,
                "scrollBandMean": number(row.scrollBandMean),
                "scrollBandMax": number(row.scrollBandMax), "textInBand": row.textInBand,
            ]
        }
        return ["note": note, "rows": encoded]
    }
}
