#if canImport(UIKit)
import SwiftUI

/// The rendered Markdown document, with its YAML front matter above it (RC30). Upstream shows the
/// header as a key/value table and renders only the body; an unreadable header leaves the source
/// whole (see `MarkdownFrontMatterDocument.parse`).
struct FileMarkdownRenderedPreview: View {
    /// Parsed once per source, like upstream's `useMemo([source])`, rather than on every
    /// `body` evaluation (colour scheme, Dynamic Type and link-environment changes each run it).
    private let document: MarkdownFrontMatterDocument

    @Environment(\.openURL) private var openURL
    /// Settings → General → Layout: Markdown previews sit on the same reading column as chat.
    @AppStorage(ClaudeContentWidth.storageKey) private var contentWidthRaw =
        ClaudeContentWidth.defaultRaw

    private var contentMaxWidth: CGFloat? {
        ClaudeContentWidth.maxWidth(contentWidthRaw)
    }

    init(text: String) {
        document = MarkdownFrontMatterDocument.parse(text)
    }

    var body: some View {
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
            .frame(maxWidth: contentMaxWidth ?? .infinity, alignment: .leading)
            .padding(Space.lg)
            .frame(maxWidth: .infinity)
        }
    }
}
#endif
