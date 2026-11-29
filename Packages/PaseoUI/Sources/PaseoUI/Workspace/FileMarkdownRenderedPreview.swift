#if canImport(UIKit)
import SwiftUI

/// The rendered Markdown document, with its YAML front matter above it (RC30). Upstream shows the
/// header as a key/value table and renders only the body; an unreadable header leaves the source
/// whole (see `MarkdownFrontMatterDocument.parse`).
struct FileMarkdownRenderedPreview: View {
    let text: String

    @Environment(\.openURL) private var openURL

    var body: some View {
        let document = MarkdownFrontMatterDocument.parse(text)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !document.rows.isEmpty {
                    MarkdownFrontMatterTable(rows: document.rows)
                        .padding(.bottom, Space.xxl)
                }
                ClaudeMarkdownView(
                    document.body, theme: ClaudeProse.theme(bodySize: 14)
                ) { action in
                    if case .openLink(let url) = action { openURL(url) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.lg)
        }
    }
}
#endif
