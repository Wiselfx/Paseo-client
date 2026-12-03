#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

// MARK: - Thinking

/// The whole thought: paragraphs in the serif, the model's own emphasis kept (its section titles
/// arrive in bold), selectable.
struct WorkThoughtText: View {
    let text: String
    /// The run is still thinking: the growing last paragraph stays literal so a streamed
    /// token never parses Markdown; complete paragraphs parse once and stay mounted.
    var streaming = false

    var body: some View {
        let paragraphs = Self.paragraphs(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(paragraphs.enumerated(), id: \.offset) { index, paragraph in
                // Complete paragraphs parse once through the cache; only the growing last one is literal.
                Text(Self.styled(paragraph, streaming: streaming && index == paragraphs.count - 1))
                    .font(.paseo(.processTitle))
                    .lineSpacing(5)
                    .foregroundStyle(Palette.secondaryInk)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    static func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// A paragraph's inline Markdown (the model's `**titles**`), parsed once per paragraph.
    /// While the run streams the paragraph is still growing, so it stays literal: parsing each
    /// new prefix is the per-token main-thread cost the cache cannot absorb.
    static func styled(_ paragraph: String, streaming: Bool) -> AttributedString {
        if streaming { return AttributedString(paragraph) }
        if let cached = styledCache.value(for: paragraph) { return cached }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        let styled =
            (try? AttributedString(markdown: paragraph, options: options)) ?? AttributedString(paragraph)
        styledCache.setValue(styled, for: paragraph)
        return styled
    }

    private static let styledCache = ProseCache<String, AttributedString>(
        budget: 2 * 1024 * 1024, countLimit: 512, cost: { key, _ in key.utf8.count * 3 })
}
#endif
