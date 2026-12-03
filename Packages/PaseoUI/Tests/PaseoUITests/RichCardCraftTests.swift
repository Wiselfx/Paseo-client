#if canImport(UIKit)
import SwiftUI
import Testing
import UIKit

@testable import PaseoUI

/// P09: the rich rows reserve their geometry before data, and the cache keys that must survive a
/// relaunch are built from a stable digest instead of `hashValue`.
@MainActor
struct RichCardCraftTests {
    private func height<V: View>(_ view: V, width: CGFloat = 320) -> CGFloat {
        UIHostingController(
            rootView: view.environment(\.dynamicTypeSize, .large)
                .environment(\.richProseWidth, width)
        )
        .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        .height
    }

    // MARK: Stable digest

    @Test func digestIsDeterministicAndPinned() {
        // FNV-1a 64-bit, pinned so a future change cannot silently make the persisted aspect
        // table unreadable across launches.
        #expect(RichDigest.hexadecimal("") == "cbf29ce484222325")
        #expect(RichDigest.hexadecimal("a") == "af63dc4c8601ec8c")
        #expect(RichDigest.hexadecimal("a") == RichDigest.hexadecimal("a"))
        #expect(RichDigest.hexadecimal("a") != RichDigest.hexadecimal("b"))
    }

    // MARK: Link row

    @Test func linkRowIsTheSameHeightWithAndWithoutItsThumbnail() {
        let bare = PaseoCard(content: RichLinkRow(
            thumbnail: nil, icon: nil,
            title: "Example domain", meta: "example.com"))
        let pictured = PaseoCard(content: RichLinkRow(
            thumbnail: UIImage(), icon: nil,
            title: "Example domain", meta: "example.com"))
        let bareHeight = height(bare)
        let picturedHeight = height(pictured)
        #expect(abs(bareHeight - picturedHeight) < 0.5)
        // 44 pt well plus the card's 12 pt padding on each side.
        #expect(bareHeight >= 67.5 && bareHeight <= 68.5, "row height was \(bareHeight)")
    }

    // MARK: File row

    @Test func fileRowIsTheSameHeightWithAndWithoutItsThumbnail() {
        let bare = PaseoCard(content: RichFileRow(
            fileName: "report.pdf", meta: "docs · 1.2 MB", glyph: "doc.richtext",
            thumbnail: nil, downloading: false))
        let pictured = PaseoCard(content: RichFileRow(
            fileName: "report.pdf", meta: "docs · 1.2 MB", glyph: "doc.richtext",
            thumbnail: UIImage(), downloading: false))
        #expect(abs(height(bare) - height(pictured)) < 0.5)
    }

    // MARK: Source preview

    @Test func sourcePreviewCapsLinesAndSaysSo() {
        let long = (0..<450).map(String.init).joined(separator: "\n")
        let capped = RichSourcePanel.capped(long)
        #expect(capped.note == "Showing 400 of 450 lines")
        #expect(
            capped.text.split(separator: "\n", omittingEmptySubsequences: false).count
                == RichMetrics.sourceRenderLineLimit)

        let short = "line one\nline two"
        let untouched = RichSourcePanel.capped(short)
        #expect(untouched.note == nil)
        #expect(untouched.text == short)
    }

    @Test func sourcePreviewCapsOneMinifiedLine() {
        let oneLine = String(repeating: "x", count: 30_000)
        let capped = RichSourcePanel.capped(oneLine)
        #expect(capped.text.count == RichMetrics.sourceRenderCharacterLimit)
        #expect(capped.note == "Showing the first 24,000 characters")
    }
}
#endif
