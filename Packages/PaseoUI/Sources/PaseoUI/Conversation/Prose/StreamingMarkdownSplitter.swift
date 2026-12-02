import Foundation
import Markdown

/// Split one growing Markdown message into sealed head parts and a changing tail.
///
/// Ported from upstream `components/markdown/streaming.ts`. Only completed lines can close a
/// block, so the boundary moves when a line completes. Blocks before the boundary are closed and
/// render the same whatever arrives later, which means each new line only parses the source after
/// the boundary. Sealing parts at `headPartLength` keeps the work of re-rendering a part bounded
/// as the reply grows, so a long reply has a few views instead of one that re-parses every token.
///
/// HTML needs its complete enclosing source, so an HTML block and everything after it stay in the
/// tail. A link definition can turn `[label]` into a link anywhere in the message, so a message
/// with a definition renders as one document.
///
/// Create one per streaming message and feed it each successive prefix.
public struct StreamingMarkdownSplitter: Sendable {
    /// One parsed top-level block and the document context it needs.
    public struct Block: Equatable, Sendable {
        /// 1-based line the block starts on, like swift-markdown's `SourceLocation.line`.
        public var startLine: Int
        /// An HTML block or inline HTML anywhere inside: keep it and later blocks in the tail.
        public var needsDocumentContext: Bool
        /// A link reference definition, which makes the whole message one document.
        public var isDefinition: Bool

        public init(
            startLine: Int, needsDocumentContext: Bool = false, isDefinition: Bool = false
        ) {
            self.startLine = startLine
            self.needsDocumentContext = needsDocumentContext
            self.isDefinition = isDefinition
        }
    }

    public struct Split: Equatable, Sendable {
        /// Closed blocks that never change again; the last one may still grow.
        public var head: [String]
        /// The last block and the unfinished line.
        public var tail: String

        public init(head: [String], tail: String) {
            self.head = head
            self.tail = tail
        }
    }

    /// Injectable parser, for tests that count how little source each line re-parses.
    public typealias Parser = @Sendable (String) -> [Block]

    /// A head part stops growing at this size: sealed parts never change again.
    public static let headPartLength = 2000

    /// The production parser: swift-markdown top-level blocks with their start lines and the
    /// document context each needs. Reference definitions are consumed by the parser, so they
    /// are found textually and reported as one synthetic block.
    public static let parseBlocks: Parser = { completeLines in
        let document = Document(parsing: completeLines, options: [.disableSmartOpts])
        var blocks = document.children.map { child in
            Block(
                startLine: child.range?.lowerBound.line ?? 0,
                needsDocumentContext: needsDocumentContext(child))
        }
        if containsDefinitionLine(completeLines) {
            blocks.append(Block(startLine: Int.max, isDefinition: true))
        }
        return blocks
    }

    private let parser: Parser
    /// Exact prefix of completed lines already scanned.
    private var completeLines = ""
    private var boundary = 0
    private var partStarts = [0]
    private var hasDefinitions = false

    public init(parser: @escaping Parser = StreamingMarkdownSplitter.parseBlocks) {
        self.parser = parser
    }

    /// Split `text`, a prefix of a message that may still grow.
    public mutating func split(_ text: String) -> Split {
        let chars = Array(text)
        var completeEnd = 0
        var cursor = chars.count - 1
        while cursor >= 0 {
            if Self.isLineBreak(chars[cursor]) {
                completeEnd = cursor + 1
                break
            }
            cursor -= 1
        }
        advance(String(chars[0..<completeEnd]))
        guard boundary > 0, boundary <= chars.count else {
            return Split(head: [], tail: text)
        }

        var head: [String] = []
        var ends = Array(partStarts.dropFirst())
        ends.append(boundary)
        for (index, start) in partStarts.enumerated() {
            let end = ends[index]
            guard start <= end, end <= chars.count else { break }
            head.append(String(chars[start..<end]))
        }
        return Split(head: head, tail: String(chars[boundary...]))
    }

    // MARK: - Advance

    private mutating func advance(_ lines: String) {
        if lines == completeLines { return }
        if !lines.hasPrefix(completeLines) {
            // Not an append: nothing settled so far is known to hold.
            boundary = 0
            partStarts = [0]
            hasDefinitions = false
        }
        completeLines = lines
        if hasDefinitions { return }

        let open = String(Array(lines)[boundary...])
        let tree = parser(open)
        if tree.contains(where: { $0.isDefinition }) {
            hasDefinitions = true
            boundary = 0
            partStarts = [0]
            return
        }

        var settled = 0
        if tree.count > 1 {
            for index in 0..<(tree.count - 1) {
                if tree[index].needsDocumentContext { break }
                // mdast starts some nodes after their indentation; the next parser needs it too.
                guard let offset = Self.lineStart(tree[index + 1].startLine, in: open) else {
                    break
                }
                settled = offset
            }
        }
        if settled == 0 { return }
        if boundary - (partStarts.last ?? 0) >= Self.headPartLength {
            partStarts.append(boundary)
        }
        boundary += settled
    }

    /// Character offset where 1-based `line` starts, or nil when it does not exist.
    private static func lineStart(_ line: Int, in text: String) -> Int? {
        guard line >= 1 else { return nil }
        if line == 1 { return 0 }
        var remaining = line - 1
        var offset = 0
        for character in text {
            if isLineBreak(character) {
                remaining -= 1
                if remaining == 0 { return offset + 1 }
            }
            offset += 1
        }
        return nil
    }

    /// A line break as Swift sees it: LF, CRLF (one grapheme) or a lone CR.
    private static func isLineBreak(_ character: Character) -> Bool {
        character == "\n" || character == "\r" || character == "\r\n"
    }

    /// The source split at line breaks, without the breaks.
    private static func lineSlices(_ text: String) -> [Substring] {
        var lines: [Substring] = []
        var start = text.startIndex
        var index = start
        while index < text.endIndex {
            if isLineBreak(text[index]) {
                lines.append(text[start..<index])
                index = text.index(after: index)
                start = index
            } else {
                index = text.index(after: index)
            }
        }
        lines.append(text[start..<text.endIndex])
        return lines
    }

    // MARK: - Parser helpers

    private static func needsDocumentContext(_ node: any Markup) -> Bool {
        if node is HTMLBlock || node is InlineHTML { return true }
        return node.children.contains { needsDocumentContext($0) }
    }

    /// A line that starts (within three spaces) with `[label]:` — a link reference definition.
    private static func containsDefinitionLine(_ text: String) -> Bool {
        for line in lineSlices(text) {
            var index = line.startIndex
            var spaces = 0
            while index < line.endIndex, line[index] == " ", spaces < 4 {
                spaces += 1
                index = line.index(after: index)
            }
            guard spaces <= 3, index < line.endIndex, line[index] == "[" else { continue }
            index = line.index(after: index)
            var hasLabel = false
            while index < line.endIndex, line[index] != "]" {
                hasLabel = true
                index = line.index(after: index)
            }
            guard hasLabel, index < line.endIndex else { continue }
            index = line.index(after: index)
            if index < line.endIndex, line[index] == ":" { return true }
        }
        return false
    }
}
