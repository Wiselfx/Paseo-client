#if canImport(UIKit)
import SwiftUI
import Testing
import UIKit

@testable import PaseoUI

/// cb5bcb5a60: a file link among other text renders through `MarkdownLinkedText`. The renderer
/// change must not change the paragraph's height, at the default size or an accessibility size.
@MainActor
struct FileLinkProseRenderTests {
    private func height<V: View>(_ view: V, typeSize: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, typeSize))
            .sizeThatFits(in: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
            .height
    }

    @Test func fileLinkParagraphRendersAtTheSameHeightAsPlainText() {
        let source = "Updated Sources/App/File0.swift and notes/turn-0.md beside it."
        let doc = MarkdownDocumentModel(source: FilePathLinks.linkified(markdown: source))
        guard case .paragraph(let content)? = doc.blocks.first else {
            Issue.record("expected one paragraph")
            return
        }
        #expect(content.containsWebLink, "the paths must linkify for this test to mean anything")
        #expect(content.soleLinkTarget == nil, "the paragraph is a link among text")

        let theme = ClaudeMarkdownTheme()
        let sizes: [DynamicTypeSize] = [.large, .accessibility3]
        for size in sizes {
            let linked = height(
                MarkdownLinkedText(
                    content: content, theme: theme, typeSize: size,
                    onAction: { _ in }, onCopy: { _ in }),
                typeSize: size)
            let plain = height(MarkdownInlineText(content: content, theme: theme), typeSize: size)
            #expect(
                abs(linked - plain) <= 2,
                "\(size): linked \(linked) vs plain \(plain) pt")
            #expect(linked > 0 && plain > 0)
        }
    }
}
#endif
