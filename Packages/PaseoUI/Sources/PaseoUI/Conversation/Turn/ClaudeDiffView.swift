#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

struct ClaudeDiffView: View {
    let path: String
    let unifiedDiff: String?
    let old: String?
    let new: String?
    /// The chat diff sheet asks for the whole file: it fills the sheet and gets the options menu
    /// in the top bar. Inline, the diff shows its first lines and opens whole in that sheet.
    var fullHeight: Bool = false

    /// Lines an inline diff shows before "Show all".
    static let inlineLines = 24

    /// The same two preferences as the workspace Changes screen (`WorkspaceChangesDiffView`).
    @AppStorage(PaseoSettingsKeys.diffHideWhitespace) private var hideWhitespace = false
    @AppStorage(PaseoSettingsKeys.diffWrapLongLines) private var wrapLongLines = false

    /// The parse, once per diff: read synchronously on first draw (no empty frame that then grows),
    /// and only again when the diff or the whitespace preference changes. The inputs are compared by
    /// identity first, so an unchanged diff costs nothing per body pass.
    private final class Parse {
        var unifiedDiff: String?
        var old: String?
        var new: String?
        var hideWhitespace = false
        var lines: [ClaudeDiffLine] = []
        var parsed = false
        /// Bumped on every parse; the syntax task keys on it instead of comparing the diff twice.
        var revision = 0
    }

    @State private var parse = Parse()
    /// Lines carrying syntax colours, valid only for the request they were built from.
    @State private var syntaxLines: SyntaxLines?

    @Environment(\.colorScheme) private var colorScheme
    /// The same choice fenced code follows (`ClaudeHighlightedCode`): a diff must not keep the
    /// One palettes while the code beside it draws the theme the reader picked.
    @AppStorage(ClaudeSyntaxTheme.storageKey) private var syntaxThemeChoice =
        ClaudeSyntaxTheme.defaultValue.rawValue

    private var syntaxTheme: ClaudeCodeSyntaxTheme {
        let choice = ClaudeSyntaxTheme(rawValue: syntaxThemeChoice) ?? .defaultValue
        return choice.resolved(dark: colorScheme == .dark)
    }

    private var lines: [ClaudeDiffLine] {
        if !parse.parsed || parse.unifiedDiff != unifiedDiff || parse.old != old || parse.new != new
            || parse.hideWhitespace != hideWhitespace
        {
            let raw = ClaudeDiffLine.parse(unifiedDiff: unifiedDiff, old: old, new: new)
            parse.lines = hideWhitespace ? ClaudeDiffLine.hidingWhitespaceOnly(raw) : raw
            parse.unifiedDiff = unifiedDiff
            parse.old = old
            parse.new = new
            parse.hideWhitespace = hideWhitespace
            parse.revision &+= 1
            parse.parsed = true
        }
        return parse.lines
    }

    /// Inputs of the syntax pass. The revision covers the diff and the whitespace preference;
    /// the syntax theme changes the colours without changing the lines.
    private struct HighlightRequest: Equatable {
        let path: String
        let revision: Int
        let theme: ClaudeCodeSyntaxTheme
    }

    private struct SyntaxLines {
        let request: HighlightRequest
        let lines: [ClaudeDiffLine]
    }

    private var highlightRequest: HighlightRequest {
        HighlightRequest(path: path, revision: parse.revision, theme: syntaxTheme)
    }

    var body: some View {
        let parsed = self.lines
        let request = highlightRequest
        let lines: [ClaudeDiffLine] =
            if let syntaxLines, syntaxLines.request == request {
                syntaxLines.lines
            } else {
                parsed
            }
        VStack(alignment: .leading, spacing: 0) {
            Text(path)
                .font(.paseo(.codeSmall))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
                .truncationMode(.head)
                .padding(.horizontal, Space.md)
                .padding(.vertical, 9)
            ClaudeDivider()
            if fullHeight {
                DiffSheetScroll(lines: lines, wrap: wrapLongLines)
            } else {
                DiffInlinePreview(
                    lines: lines, wrap: wrapLongLines,
                    document: ClaudeDiffDocument(
                        path: path, unifiedDiff: unifiedDiff, old: old, new: new))
            }
        }
        .frame(
            maxWidth: fullHeight ? .infinity : nil,
            maxHeight: fullHeight ? .infinity : nil,
            alignment: .top)
        .background(Palette.codeSurface, in: .rect(cornerRadius: fullHeight ? 0 : Radius.md))
        .overlay {
            if !fullHeight {
                RoundedRectangle(cornerRadius: Radius.md).strokeBorder(Palette.cardBorder, lineWidth: 1)
            }
        }
        .codeTypeScale()
        .toolbar {
            if fullHeight {
                ToolbarItem(placement: .topBarTrailing) {
                    DiffOptionsMenu(hideWhitespace: $hideWhitespace, wrapLongLines: $wrapLongLines)
                }
            }
        }
        .task(id: request) { await attachSyntax(request: request, lines: parsed) }
    }

    // MARK: Syntax

    /// Rebuild the old and new documents and tokenize them off the main actor, then split the
    /// coloured documents back onto the lines. The plain text is what mounts; the colours arrive
    /// without moving anything, exactly like a code block. Tokens take precedence over word
    /// segments (upstream renders one or the other), so a supported language shows syntax colours
    /// and an unsupported one keeps emphasis.
    private func attachSyntax(request: HighlightRequest, lines: [ClaudeDiffLine]) async {
        guard let language = CodeHighlightCore.language(forFile: path) else { return }
        let highlighted = await Self.withSyntax(lines, language: language, theme: request.theme)
        guard !Task.isCancelled, highlightRequest == request else { return }
        syntaxLines = SyntaxLines(request: request, lines: highlighted)
    }

    /// `@concurrent`, so the document rebuild, the join/split and the per-line slicing all run
    /// off the main actor; only the finished lines hop back.
    @concurrent private nonisolated static func withSyntax(
        _ lines: [ClaudeDiffLine], language: String, theme: ClaudeCodeSyntaxTheme
    ) async -> [ClaudeDiffLine] {
        let documents = ClaudeDiffLine.syntaxDocuments(lines)
        let oldText = documents.old.map { $0.code }.joined(separator: "\n")
        let newText = documents.new.map { $0.code }.joined(separator: "\n")
        var oldHighlight: AttributedString?
        if !oldText.isEmpty {
            oldHighlight = await CodeHighlighter.shared.highlight(
                oldText, language: language, theme: theme)
        }
        var newHighlight: AttributedString?
        if !newText.isEmpty {
            newHighlight = await CodeHighlighter.shared.highlight(
                newText, language: language, theme: theme)
        }
        guard oldHighlight != nil || newHighlight != nil else { return lines }
        let oldLines = oldHighlight.map { splitIntoLines($0) } ?? []
        let newLines = newHighlight.map { splitIntoLines($0) } ?? []
        var positions: [Int: Int] = [:]
        positions.reserveCapacity(lines.count)
        for (index, line) in lines.enumerated() { positions[line.id] = index }

        var result = lines
        for (offset, entry) in documents.old.enumerated() where offset < oldLines.count {
            if let index = positions[entry.id] {
                result[index].syntax = prefixed(oldLines[offset], line: lines[index])
            }
        }
        // Context lines belong to both documents; the new side is the one the reader sees.
        for (offset, entry) in documents.new.enumerated() where offset < newLines.count {
            if let index = positions[entry.id] {
                result[index].syntax = prefixed(newLines[offset], line: lines[index])
            }
        }
        return result
    }

    /// The sign is part of the rendered line but not of the highlighted code. `codeText` strips a
    /// prefix only when the line actually carries one, so re-add exactly that much: an unprefixed
    /// context line (`diff --git …`, `\ No newline …`) has no sign to add back, and taking its
    /// first character would duplicate it.
    nonisolated private static func prefixed(
        _ code: AttributedString, line: ClaudeDiffLine
    ) -> AttributedString {
        let sign: String =
            switch line.kind {
            case .added: line.text.hasPrefix("+") ? "+" : ""
            case .removed: line.text.hasPrefix("-") ? "-" : ""
            case .context: line.text.hasPrefix(" ") ? " " : ""
            case .header: ""
            }
        guard !sign.isEmpty else { return code }
        var out = AttributedString(sign)
        out += code
        return out
    }

    /// Split a whole-document highlight back into per-line values, keeping the attributes of each
    /// slice. Slicing the document (rather than rebuilding runs) keeps every token's colour exact.
    nonisolated private static func splitIntoLines(_ attributed: AttributedString) -> [AttributedString] {
        var lines: [AttributedString] = []
        var start = attributed.startIndex
        for index in attributed.characters.indices where attributed.characters[index] == "\n" {
            lines.append(AttributedString(attributed[start..<index]))
            start = attributed.characters.index(after: index)
        }
        lines.append(AttributedString(attributed[start...]))
        return lines
    }
}
#endif
