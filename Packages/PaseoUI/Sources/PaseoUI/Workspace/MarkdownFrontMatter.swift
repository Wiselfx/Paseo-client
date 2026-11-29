#if canImport(UIKit)
import Foundation

/// The parsed shape of a Markdown file preview (RC30): the YAML front matter as key/value rows,
/// and the Markdown body that follows it.
///
/// Upstream (`app/src/file-panels/markdown-preview/document.ts`) reads the header with the `yaml`
/// package and formats each top-level entry. This app has no YAML dependency, so
/// `MarkdownFrontMatterParser` covers the subset front matter actually uses. Whenever the header
/// cannot be read — an invalid scalar, a non-mapping root, a reference or anchor we do not follow
/// — the whole source is returned unchanged. Upstream does the same ("preserve unsafe frontmatter
/// source"): a bad header is shown in full, never silently dropped.
struct MarkdownFrontMatterDocument {
    struct Row: Identifiable, Equatable, Sendable {
        let key: String
        let value: String

        var id: String { key }
    }

    let rows: [Row]
    let body: String

    static func parse(_ source: String) -> Self {
        guard let parsed = MarkdownFrontMatterParser.parse(source) else {
            return Self(rows: [], body: source)
        }
        return Self(
            rows: parsed.entries.map { Row(key: $0.key, value: $0.value.display) },
            body: parsed.body)
    }
}
#endif
