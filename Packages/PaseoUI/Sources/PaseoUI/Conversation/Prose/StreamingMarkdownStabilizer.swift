import Foundation

/// Stabilize incomplete Markdown while a reply streams.
///
/// Ported from upstream `components/markdown/streaming-stabilize.ts`. A streaming reply is
/// parsed from the first character; before the remainder arrives, half-formed syntax renders
/// as raw markers and then snaps into place. This pass keeps the visible Markdown in the shape
/// it will finish in:
///
/// - open inline constructs are closed (code spans, emphasis, strong, strikethrough);
/// - an unfinished link keeps its label but points at an inert sentinel, so it is styled as a
///   link and opens nothing until its destination closes;
/// - incomplete block prefixes are withheld: ATX headings without text, Setext underlines,
///   empty list/task markers, empty quotes and admonitions, opening and partial closing code
///   fences, unconfirmed tables, images and HTML tags;
/// - the rest of the source is returned unchanged.
///
/// Only call while the turn is streaming; completed text bypasses this and renders exactly as
/// history does. The type keeps its completed-line fence scan so each frame only walks the
/// active tail.
public struct StreamingMarkdownStabilizer: Sendable {
    /// The destination an incomplete link points at while streaming. `ClaudeMarkdownView`
    /// styles it as a link and drops the tap before it becomes a `MarkdownAction`.
    /// Upstream: `PENDING_MARKDOWN_LINK`.
    /// A host makes this parse as an absolute URL in every renderer, so the label keeps its
    /// link styling; a bare `scheme:` destination is not guaranteed to.
    public static let pendingLinkDestination = "paseo-pending-link://pending"
    /// The scheme of `pendingLinkDestination`, for dropping its tap.
    public static let pendingLinkScheme = "paseo-pending-link"

    private var checkpoint = FenceScanCheckpoint()

    public init() {}

    /// Stabilize one frame's streaming source. Calls must advance through prefixes of the same
    /// message; a different or shorter source resets the checkpoint.
    public mutating func stabilize(_ source: String) -> String {
        stabilizeChars(Array(source))
    }

    /// Cold stabilization: no checkpoint, as `stabilizeStreamingMarkdown` upstream.
    public static func stabilizeStreamingMarkdown(_ source: String) -> String {
        var stabilizer = Self()
        return stabilizer.stabilizeChars(Array(source))
    }

    // MARK: - Checkpoint

    private struct FenceScanCheckpoint: Sendable {
        /// Exact prefix of completed lines already scanned (ends at a newline, or is empty).
        var scannedPrefix: [Character] = []
        var openFence: OpenFence?
        var listContentIndent = 0
        /// Start offset of the most recent closing fence line, or -1 if none.
        var lastClosedFenceLineStart = -1
    }

    private struct OpenFence: Sendable {
        var char: Character
        var length: Int
        var lineStart: Int
        var quoteDepth: Int
        var maxCloseIndent: Int
        var hasContent: Bool
    }

    private struct FenceStepState {
        var openFence: OpenFence?
        var listContentIndent = 0
        var lastClosedFenceLineStart = -1
    }

    private struct LineSlice {
        var start: Int
        var end: Int
        /// Offset before any trailing `\r` or `\n`.
        var contentEnd: Int
    }

    // MARK: - Entry

    private mutating func stabilizeChars(_ source: [Character]) -> String {
        if source.isEmpty { return "" }
        let endsWithNewline = sourceEndsWithNewline(source)

        // 1. Fenced code blocks (top-level, quoted, or inside lists).
        let fence = resolveFenceState(source, &checkpoint)
        if let open = fence.openFence {
            if !open.hasContent { return string(source, 0..<open.lineStart) }
            if !endsWithNewline, let last = prevLineSlice(source, source.count) {
                let lastText = Array(source[last.start..<last.contentEnd])
                let quote = stripBlockquotes(lastText)
                if quote.quoteDepth == open.quoteDepth,
                    isPartialClosingFence(
                        lastText, from: quote.offset, maxIndent: open.maxCloseIndent,
                        char: open.char, openLength: open.length)
                        || (open.quoteDepth > 0
                            && isBlankRest(lastText, from: quote.offset))
                {
                    return string(source, 0..<last.start)
                }
            }
            return String(source)
        }

        // 2. Trailing GFM table: no header flash before its separator confirms it.
        if let table = stabilizeTrailingTable(source, endsWithNewline: endsWithNewline) {
            return String(table)
        }

        // 3. A trailing incomplete or body-less GitHub admonition header.
        if let admonition = stripPendingAdmonition(source) { return String(admonition) }

        // 4. Trailing incomplete block-start markers.
        let lastClosed = fence.lastClosedFenceLineStart
        let blockStabilized = stripTrailingIncompleteBlockPrefix(
            source, lastClosedFenceLineStart: lastClosed)
        if blockStabilized != source { return String(blockStabilized) }

        // 5. The trailing active inline block.
        let active = findActiveInlineBlockStart(source, lastClosedFenceLineStart: lastClosed)
        let inlineStabilized = stabilizeInlineBlock(
            source, blockStart: active.blockStart, lineContentStarts: active.lineContentStarts)
        if inlineStabilized == source { return String(source) }

        // An inline pass can leave an empty marker behind (`## **` -> `## `); withhold it.
        return String(
            stripTrailingIncompleteBlockPrefix(
                inlineStabilized, lastClosedFenceLineStart: lastClosed))
    }

    // MARK: - Line helpers

    private func string(_ source: [Character], _ range: Range<Int>) -> String {
        String(source[range])
    }

    private func lastCr(in source: [Character], minOffset: Int, maxExclusive: Int) -> Int {
        var index = maxExclusive - 1
        while index >= minOffset {
            if source[index] == "\r" { return index }
            index -= 1
        }
        return -1
    }

    private func prevLineSlice(_ source: [Character], _ endOffset: Int) -> LineSlice? {
        if endOffset <= 0 { return nil }
        var contentEnd = endOffset
        if source[contentEnd - 1] == "\n" {
            contentEnd -= 1
            if contentEnd > 0, source[contentEnd - 1] == "\r" { contentEnd -= 1 }
        } else if source[contentEnd - 1] == "\r" {
            contentEnd -= 1
        }
        var prevLf = -1
        if contentEnd > 0 {
            var index = contentEnd - 1
            while index >= 0 {
                if source[index] == "\n" {
                    prevLf = index
                    break
                }
                index -= 1
            }
        }
        let prevCr = lastCr(in: source, minOffset: prevLf + 1, maxExclusive: contentEnd)
        let start = max(prevLf, prevCr) + 1
        return LineSlice(start: start, end: endOffset, contentEnd: contentEnd)
    }

    private func sourceEndsWithNewline(_ source: [Character]) -> Bool {
        guard let last = source.last else { return false }
        return last == "\n" || last == "\r"
    }

    private func lastCompletedLineEnd(_ source: [Character]) -> Int {
        var lastLf = -1
        var index = source.count - 1
        while index >= 0 {
            if source[index] == "\n" {
                lastLf = index
                break
            }
            index -= 1
        }
        let lastCr = lastCr(in: source, minOffset: lastLf + 1, maxExclusive: source.count)
        let lastBreak = max(lastLf, lastCr)
        return lastBreak == -1 ? 0 : lastBreak + 1
    }

    private func lineChars(_ source: [Character], _ line: LineSlice) -> [Character] {
        Array(source[line.start..<line.contentEnd])
    }

    // MARK: - Block-level scanners

    private func stripBlockquotes(_ line: [Character]) -> (quoteDepth: Int, offset: Int) {
        var offset = 0
        var quoteDepth = 0
        while offset < line.count {
            var spaces = 0
            var cursor = offset
            while cursor < line.count, line[cursor] == " ", spaces < 3 {
                cursor += 1
                spaces += 1
            }
            guard cursor < line.count, line[cursor] == ">" else { break }
            quoteDepth += 1
            cursor += 1
            if cursor < line.count, line[cursor] == " " || line[cursor] == "\t" { cursor += 1 }
            offset = cursor
        }
        return (quoteDepth, offset)
    }

    private func measureIndent(_ line: [Character], from: Int) -> (spaces: Int, offset: Int) {
        var spaces = 0
        var offset = from
        while offset < line.count {
            let ch = line[offset]
            if ch == " " {
                spaces += 1
                offset += 1
            } else if ch == "\t" {
                spaces += 4 - (spaces % 4)
                offset += 1
            } else {
                break
            }
        }
        return (spaces, offset)
    }

    private func matchListMarker(
        _ line: [Character], from: Int
    ) -> (markerEnd: Int, contentIndent: Int)? {
        let indent = measureIndent(line, from: from)
        if indent.offset >= line.count { return nil }
        let ch = line[indent.offset]
        if ch == "-" || ch == "*" || ch == "+" {
            let after = indent.offset + 1
            if after < line.count, line[after] == " " || line[after] == "\t" {
                return (after + 1, indent.spaces + 2)
            }
            return nil
        }
        if ch.isNumber, ch.isASCII {
            var cursor = indent.offset
            while cursor < line.count, line[cursor].isNumber, cursor - indent.offset < 9 {
                cursor += 1
            }
            if cursor < line.count, line[cursor] == "." || line[cursor] == ")" {
                let after = cursor + 1
                if after < line.count, line[after] == " " || line[after] == "\t" {
                    return (after + 1, indent.spaces + (after - indent.offset) + 1)
                }
            }
        }
        return nil
    }

    private func parseFenceOpener(
        _ line: [Character], from: Int, maxIndent: Int
    ) -> (char: Character, length: Int, info: String)? {
        let indent = measureIndent(line, from: from)
        if indent.spaces > maxIndent || indent.offset >= line.count { return nil }
        let ch = line[indent.offset]
        guard ch == "`" || ch == "~" else { return nil }
        var cursor = indent.offset
        while cursor < line.count, line[cursor] == ch { cursor += 1 }
        let length = cursor - indent.offset
        if length < 3 { return nil }
        let info = String(line[cursor...])
        if ch == "`", info.contains("`") { return nil }
        return (ch, length, info)
    }

    private func isClosingFence(
        _ line: [Character], from: Int, maxIndent: Int, char: Character, minLength: Int
    ) -> Bool {
        let indent = measureIndent(line, from: from)
        if indent.spaces > maxIndent || indent.offset >= line.count { return false }
        guard line[indent.offset] == char else { return false }
        var cursor = indent.offset
        while cursor < line.count, line[cursor] == char { cursor += 1 }
        if cursor - indent.offset < minLength { return false }
        while cursor < line.count {
            if line[cursor] != " " && line[cursor] != "\t" { return false }
            cursor += 1
        }
        return true
    }

    private func isPartialClosingFence(
        _ line: [Character], from: Int, maxIndent: Int, char: Character, openLength: Int
    ) -> Bool {
        let indent = measureIndent(line, from: from)
        if indent.spaces > maxIndent || indent.offset >= line.count { return false }
        guard line[indent.offset] == char else { return false }
        var cursor = indent.offset
        while cursor < line.count, line[cursor] == char { cursor += 1 }
        let runLength = cursor - indent.offset
        return cursor == line.count && runLength >= 1 && runLength < openLength
    }

    private func isBlankRest(_ line: [Character], from: Int) -> Bool {
        var index = from
        while index < line.count {
            if line[index] != " " && line[index] != "\t" { return false }
            index += 1
        }
        return true
    }

    private func stepFenceLine(
        _ line: [Character], lineStart: Int, isTrailingPartialLine: Bool,
        state: inout FenceStepState
    ) {
        let quote = stripBlockquotes(line)
        if let open = state.openFence {
            if quote.quoteDepth < open.quoteDepth {
                // Leaving the blockquote closes a fence opened inside it.
                state.openFence = nil
            } else if isClosingFence(
                line, from: quote.offset, maxIndent: open.maxCloseIndent,
                char: open.char, minLength: open.length)
            {
                state.lastClosedFenceLineStart = lineStart
                state.openFence = nil
                return
            } else {
                let partialCloser =
                    isTrailingPartialLine && quote.quoteDepth == open.quoteDepth
                    && isPartialClosingFence(
                        line, from: quote.offset, maxIndent: open.maxCloseIndent,
                        char: open.char, openLength: open.length)
                if !partialCloser, !isBlankRest(line, from: quote.offset) {
                    state.openFence?.hasContent = true
                }
                return
            }
        }

        if isBlankRest(line, from: quote.offset) { return }

        var cursor = quote.offset
        var lineIndentBase = state.listContentIndent
        let firstSpaces = measureIndent(line, from: cursor).spaces
        if firstSpaces < state.listContentIndent {
            state.listContentIndent = 0
            lineIndentBase = 0
        }
        while let marker = matchListMarker(line, from: cursor) {
            state.listContentIndent = marker.contentIndent
            lineIndentBase = marker.contentIndent
            cursor = marker.markerEnd
        }

        if let opener = parseFenceOpener(line, from: cursor, maxIndent: lineIndentBase + 3) {
            state.openFence = OpenFence(
                char: opener.char, length: opener.length, lineStart: lineStart,
                quoteDepth: quote.quoteDepth, maxCloseIndent: lineIndentBase + 3,
                hasContent: false)
        }
    }

    private func advanceFenceRange(
        _ source: [Character], from: Int, to: Int, state: inout FenceStepState
    ) {
        var start = from
        var index = from
        while index < to {
            let ch = source[index]
            if ch == "\n" || ch == "\r" {
                let contentEnd = index
                if ch == "\r", index + 1 < to, source[index + 1] == "\n" { index += 1 }
                stepFenceLine(
                    Array(source[start..<contentEnd]), lineStart: start,
                    isTrailingPartialLine: false, state: &state)
                start = index + 1
            }
            index += 1
        }
        if start < to {
            stepFenceLine(
                Array(source[start..<to]), lineStart: start, isTrailingPartialLine: false,
                state: &state)
        }
    }

    private func resolveFenceState(
        _ source: [Character], _ checkpoint: inout FenceScanCheckpoint
    ) -> (openFence: OpenFence?, lastClosedFenceLineStart: Int) {
        let completedEnd = lastCompletedLineEnd(source)
        var state = FenceStepState()
        var scanFrom = 0
        var matchedPrefix = false

        if completedEnd >= checkpoint.scannedPrefix.count,
            prefix(source, checkpoint.scannedPrefix)
        {
            matchedPrefix = true
            state.openFence = checkpoint.openFence
            state.listContentIndent = checkpoint.listContentIndent
            state.lastClosedFenceLineStart = checkpoint.lastClosedFenceLineStart
            scanFrom = checkpoint.scannedPrefix.count
        }

        if completedEnd > scanFrom {
            advanceFenceRange(source, from: scanFrom, to: completedEnd, state: &state)
        }

        if !matchedPrefix || completedEnd != checkpoint.scannedPrefix.count {
            checkpoint.scannedPrefix = Array(source[0..<completedEnd])
            checkpoint.openFence = state.openFence
            checkpoint.listContentIndent = state.listContentIndent
            checkpoint.lastClosedFenceLineStart = state.lastClosedFenceLineStart
        }

        if completedEnd < source.count {
            stepFenceLine(
                Array(source[completedEnd...]), lineStart: completedEnd,
                isTrailingPartialLine: true, state: &state)
        }

        return (state.openFence, state.lastClosedFenceLineStart)
    }

    private func prefix(_ source: [Character], _ candidate: [Character]) -> Bool {
        guard candidate.count <= source.count else { return false }
        return Array(source[0..<candidate.count]) == candidate
    }

    // MARK: - Tables

    private struct TableCells {
        var cells: [String]
        var endsWithUnescapedPipe: Bool
    }

    private func splitTableCells(_ row: String) -> TableCells {
        let chars = Array(row.trimmingCharacters(in: .whitespacesAndNewlines))
        var cells: [String] = []
        var current: [Character] = []
        var escaped = false
        var endsWithUnescapedPipe = false

        for (index, ch) in chars.enumerated() {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" {
                current.append(ch)
                escaped = true
                continue
            }
            if ch == "|" {
                cells.append(String(current))
                current = []
                if index == chars.count - 1 { endsWithUnescapedPipe = true }
                continue
            }
            current.append(ch)
        }
        cells.append(String(current))

        if chars.first == "|", !cells.isEmpty { cells.removeFirst() }
        if endsWithUnescapedPipe, !cells.isEmpty { cells.removeLast() }
        return TableCells(cells: cells, endsWithUnescapedPipe: endsWithUnescapedPipe)
    }

    private func isTableSeparatorCell(_ cell: String) -> Bool {
        var chars = Array(cell)
        var index = 0
        while index < chars.count, chars[index] == " " || chars[index] == "\t" { index += 1 }
        if index < chars.count, chars[index] == ":" { index += 1 }
        var dashes = 0
        while index < chars.count, chars[index] == "-" {
            dashes += 1
            index += 1
        }
        if dashes < 1 { return false }
        if index < chars.count, chars[index] == ":" { index += 1 }
        while index < chars.count, chars[index] == " " || chars[index] == "\t" { index += 1 }
        return index == chars.count
    }

    private func isPotentialTableSeparator(_ rest: String) -> Bool {
        !rest.isEmpty && rest.allSatisfy { " \t|:-".contains($0) }
    }

    private func collectTrailingTableLines(
        _ source: [Character], quoteDepth: Int
    ) -> [LineSlice] {
        var collected: [LineSlice] = []
        var cursor = source.count
        while cursor > 0 {
            guard let line = prevLineSlice(source, cursor) else { break }
            let text = lineChars(source, line)
            let quote = stripBlockquotes(text)
            if quote.quoteDepth != quoteDepth { break }
            let indent = measureIndent(text, from: quote.offset)
            if indent.spaces > 3 || indent.offset >= text.count || text[indent.offset] != "|" {
                break
            }
            collected.append(line)
            cursor = line.start
        }
        return Array(collected.reversed())
    }

    private func isValidTableSeparator(
        headerCellsCount: Int, sepRest: String
    ) -> (valid: Bool, endsWithUnescapedPipe: Bool) {
        guard headerCellsCount > 0, isPotentialTableSeparator(sepRest) else {
            return (false, false)
        }
        let sep = splitTableCells(sepRest)
        let valid =
            sep.cells.count >= headerCellsCount
            && sep.cells.allSatisfy(isTableSeparatorCell)
        return (valid, sep.endsWithUnescapedPipe)
    }

    private func stabilizeTrailingTable(
        _ source: [Character], endsWithNewline: Bool
    ) -> [Character]? {
        guard let last = prevLineSlice(source, source.count) else { return nil }
        let lastText = lineChars(source, last)
        let lastQuote = stripBlockquotes(lastText)
        if isBlankRest(lastText, from: lastQuote.offset) { return nil }
        let lastIndent = measureIndent(lastText, from: lastQuote.offset)
        if lastIndent.spaces > 3 || lastIndent.offset >= lastText.count
            || lastText[lastIndent.offset] != "|"
        {
            return nil
        }

        let tableLines = collectTrailingTableLines(source, quoteDepth: lastQuote.quoteDepth)
        if tableLines.isEmpty { return nil }
        if tableLines.count == 1 { return Array(source[0..<tableLines[0].start]) }

        func restAt(_ line: LineSlice) -> String {
            let text = lineChars(source, line)
            let quote = stripBlockquotes(text)
            return String(text[quote.offset...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let header = splitTableCells(restAt(tableLines[0]))
        let sepRest = restAt(tableLines[1])
        if !isPotentialTableSeparator(sepRest) { return nil }

        let sep = isValidTableSeparator(headerCellsCount: header.cells.count, sepRest: sepRest)
        if tableLines.count == 2 {
            let complete =
                sep.valid
                && (endsWithNewline || !header.endsWithUnescapedPipe
                    || sep.endsWithUnescapedPipe)
            return complete ? source : Array(source[0..<tableLines[0].start])
        }
        if !sep.valid { return nil }
        if endsWithNewline { return source }

        let lastRowLine = tableLines[tableLines.count - 1]
        let lastRow = splitTableCells(restAt(lastRowLine))
        let lastRowComplete =
            header.endsWithUnescapedPipe && lastRow.endsWithUnescapedPipe
            && lastRow.cells.count >= header.cells.count
        return lastRowComplete ? source : Array(source[0..<lastRowLine.start])
    }

    // MARK: - Admonitions and block prefixes

    private static let admonitionTypes = ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"]

    private func isAdmonitionPrefix(_ rest: String) -> Bool {
        var chars = Array(rest)
        while let last = chars.last, last == " " || last == "\t" { chars.removeLast() }
        let trimmed = String(chars)
        if trimmed == "[" || trimmed == "[!" { return true }
        guard trimmed.hasPrefix("[!") else { return false }
        let inner = String(trimmed.dropFirst(2))
        let closed = inner.hasSuffix("]")
        let name = (closed ? String(inner.dropLast()) : inner).uppercased()
        guard !name.isEmpty, name.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
        if closed { return Self.admonitionTypes.contains(name) }
        return Self.admonitionTypes.contains { $0.hasPrefix(name) }
    }

    private func stripPendingAdmonition(_ source: [Character]) -> [Character]? {
        guard let last = prevLineSlice(source, source.count) else { return nil }
        let lastText = lineChars(source, last)
        let lastQuote = stripBlockquotes(lastText)
        if lastQuote.quoteDepth == 0 { return nil }

        var firstLine = last
        var cursor = last.start
        var hasNonBlankTrailing = !isBlankRest(lastText, from: lastQuote.offset)
        while cursor > 0 {
            guard let previous = prevLineSlice(source, cursor) else { break }
            let text = lineChars(source, previous)
            let quote = stripBlockquotes(text)
            if quote.quoteDepth < lastQuote.quoteDepth { break }
            if !isBlankRest(text, from: quote.offset) {
                // More than one non-blank line in the quote means body text arrived.
                if hasNonBlankTrailing { return nil }
                hasNonBlankTrailing = true
            }
            firstLine = previous
            cursor = previous.start
        }

        let firstText = lineChars(source, firstLine)
        let firstQuote = stripBlockquotes(firstText)
        var rest = Array(firstText[firstQuote.offset...])
        while let first = rest.first, first == " " || first == "\t" { rest.removeFirst() }
        return isAdmonitionPrefix(String(rest)) ? Array(source[0..<firstLine.start]) : nil
    }

    private func isATXHeadingPrefix(_ trimmed: [Character]) -> Bool {
        var hashes = 0
        while hashes < trimmed.count, hashes < 7, trimmed[hashes] == "#" { hashes += 1 }
        guard hashes >= 1, hashes <= 6 else { return false }
        if hashes == trimmed.count { return true }
        return trimmed[hashes] == " " || trimmed[hashes] == "\t"
    }

    private func isThematicBreakLine(_ trimmed: [Character]) -> Bool {
        guard let marker = trimmed.first, marker == "-" || marker == "*" || marker == "_" else {
            return false
        }
        var count = 0
        for ch in trimmed {
            if ch == marker {
                count += 1
            } else if ch != " " && ch != "\t" {
                return false
            }
        }
        return count >= 3
    }

    private func isParagraphLineForSetext(
        _ source: [Character], _ line: LineSlice, expectedQuoteDepth: Int,
        lastClosedFenceLineStart: Int
    ) -> Bool {
        if line.start == lastClosedFenceLineStart { return false }
        let text = lineChars(source, line)
        let quote = stripBlockquotes(text)
        if quote.quoteDepth != expectedQuoteDepth { return false }
        let rest = Array(text[quote.offset...])
        if isBlankRest(rest, from: 0) { return false }
        let indent = measureIndent(rest, from: 0)
        if indent.spaces > 3 { return false }
        let trimmed = Array(rest[indent.offset...])
        if isATXHeadingPrefix(trimmed) { return false }
        if isThematicBreakLine(trimmed) { return false }
        return true
    }

    private func peelListMarkers(
        _ line: [Character], from: Int
    ) -> (cursor: Int, peeledList: Bool, lastListChar: Character?) {
        var cursor = from
        var peeledList = false
        var lastListChar: Character?
        while let marker = matchListMarker(line, from: cursor) {
            let firstNonSpace = measureIndent(line, from: cursor).offset
            lastListChar = line[firstNonSpace]
            peeledList = true
            cursor = marker.markerEnd
        }
        return (cursor, peeledList, lastListChar)
    }

    private func isIncompleteBlockMarker(_ rest: [Character]) -> Bool {
        let indent = measureIndent(rest, from: 0)
        let trimmed = Array(rest[indent.offset...])
        if trimmed.isEmpty { return false }
        if isBulletOnly(trimmed) || isOrderedOnly(trimmed) { return true }
        if indent.spaces > 3 { return false }
        if isATXOnly(trimmed) { return true }
        if isPartialFenceRun(trimmed) { return true }
        return isThematicPrefix(trimmed)
    }

    private func isBulletOnly(_ trimmed: [Character]) -> Bool {
        guard let first = trimmed.first, first == "-" || first == "*" || first == "+" else {
            return false
        }
        return trimmed.dropFirst().allSatisfy { $0 == " " || $0 == "\t" }
    }

    private func isOrderedOnly(_ trimmed: [Character]) -> Bool {
        var index = 0
        while index < trimmed.count, trimmed[index].isNumber, index < 4 { index += 1 }
        guard index > 0 else { return false }
        if index < trimmed.count, trimmed[index] == "." || trimmed[index] == ")" { index += 1 }
        while index < trimmed.count {
            if trimmed[index] != " " && trimmed[index] != "\t" { return false }
            index += 1
        }
        return true
    }

    private func isATXOnly(_ trimmed: [Character]) -> Bool {
        var hashes = 0
        while hashes < trimmed.count, trimmed[hashes] == "#" { hashes += 1 }
        guard hashes <= 6 else { return false }
        return hashes > 0 && trimmed.dropFirst(hashes).allSatisfy { $0 == " " || $0 == "\t" }
    }

    private func isPartialFenceRun(_ trimmed: [Character]) -> Bool {
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return false }
        let count = trimmed.count(where: { $0 == marker })
        return count == trimmed.count && count >= 1 && count <= 2
    }

    private func isThematicPrefix(_ trimmed: [Character]) -> Bool {
        if isThematicBreakLine(trimmed) { return true }
        guard let marker = trimmed.first, marker == "*" || marker == "_" || marker == "-" else {
            return false
        }
        let count = trimmed.count(where: { $0 == marker })
        return count >= 2 && trimmed.allSatisfy { $0 == marker || $0 == " " || $0 == "\t" }
    }

    private func isIncompleteTaskPrefix(
        peeledList: Bool, lastListChar: Character?, rest: [Character]
    ) -> Bool {
        guard peeledList, let lastListChar,
            lastListChar == "-" || lastListChar == "*" || lastListChar == "+"
        else { return false }
        var index = 0
        guard index < rest.count, rest[index] == "[" else { return false }
        index += 1
        if index < rest.count {
            let marker = rest[index]
            if marker == " " || marker == "x" || marker == "X" {
                index += 1
                if index < rest.count, rest[index] == "]" { index += 1 }
            }
        }
        while index < rest.count {
            if rest[index] != " " && rest[index] != "\t" { return false }
            index += 1
        }
        return true
    }

    private func stripTrailingIncompleteBlockPrefix(
        _ source: [Character], lastClosedFenceLineStart: Int
    ) -> [Character] {
        guard let last = prevLineSlice(source, source.count) else { return source }

        let endsWithNewline = sourceEndsWithNewline(source)
        let lastText = lineChars(source, last)
        let lastQuote = stripBlockquotes(lastText)
        let previous = prevLineSlice(source, last.start)
        let previousQuoteDepth = previous.map { stripBlockquotes(lineChars(source, $0)).quoteDepth } ?? 0

        if lastQuote.quoteDepth > previousQuoteDepth,
            isBlankRest(lastText, from: lastQuote.offset)
        {
            return Array(source[0..<last.start])
        }
        if endsWithNewline { return source }

        let afterQuotes = Array(lastText[lastQuote.offset...])
        let indent = measureIndent(afterQuotes, from: 0)
        let trimmed = Array(afterQuotes[indent.offset...])

        var isSetextCandidate = false
        if let previous, indent.spaces <= 3, isSetextUnderline(trimmed) {
            isSetextCandidate = isParagraphLineForSetext(
                source, previous, expectedQuoteDepth: lastQuote.quoteDepth,
                lastClosedFenceLineStart: lastClosedFenceLineStart)
        }
        if isSetextCandidate || (indent.spaces <= 3 && isReferenceDefinition(trimmed)) {
            return Array(source[0..<last.start])
        }

        let peeled = peelListMarkers(lastText, from: lastQuote.offset)
        let rest = Array(lastText[peeled.cursor...])
        if (peeled.peeledList && isBlankRest(rest, from: 0))
            || isIncompleteTaskPrefix(
                peeledList: peeled.peeledList, lastListChar: peeled.lastListChar, rest: rest)
            || isIncompleteBlockMarker(rest)
        {
            return Array(source[0..<last.start])
        }
        return source
    }

    private func isSetextUnderline(_ trimmed: [Character]) -> Bool {
        guard let marker = trimmed.first, marker == "-" || marker == "=" else { return false }
        var count = 0
        for ch in trimmed {
            if ch == marker {
                count += 1
            } else if ch != " " && ch != "\t" {
                return false
            }
        }
        return count >= 1
    }

    private func isReferenceDefinition(_ trimmed: [Character]) -> Bool {
        guard trimmed.first == "[" else { return false }
        var index = 1
        var hasLabel = false
        while index < trimmed.count, trimmed[index] != "]" {
            if trimmed[index] == "\n" { return false }
            hasLabel = true
            index += 1
        }
        guard hasLabel, index < trimmed.count, trimmed[index] == "]" else { return false }
        index += 1
        guard index < trimmed.count, trimmed[index] == ":" else { return false }
        return true
    }

    // MARK: - Active inline block

    private struct ActiveBlock {
        var blockStart: Int
        var lineContentStarts: [Int: Int]
    }

    private func findActiveInlineBlockStart(
        _ source: [Character], lastClosedFenceLineStart: Int
    ) -> ActiveBlock {
        var lineContentStarts: [Int: Int] = [:]
        guard let last = prevLineSlice(source, source.count) else {
            return ActiveBlock(blockStart: 0, lineContentStarts: lineContentStarts)
        }

        let lastQuote = stripBlockquotes(lineChars(source, last))
        var blockStart = source.count
        var cursor = source.count
        var isLast = true

        while cursor > 0 {
            guard let line = prevLineSlice(source, cursor) else { break }
            if line.start == lastClosedFenceLineStart { break }

            let text = lineChars(source, line)
            let quote = stripBlockquotes(text)
            if quote.quoteDepth != lastQuote.quoteDepth
                || isBlankRest(text, from: quote.offset)
            {
                break
            }

            let rest = Array(text[quote.offset...])
            let indent = measureIndent(rest, from: 0)
            let trimmed = Array(rest[indent.offset...])

            if indent.spaces <= 3, isATXHeadingPrefix(trimmed), !isATXOnly(trimmed) {
                if isLast {
                    let headingLength = headingMarkerLength(trimmed)
                    lineContentStarts[line.start] =
                        line.start + quote.offset + indent.offset + headingLength
                    return ActiveBlock(
                        blockStart: line.start + quote.offset + indent.offset + headingLength,
                        lineContentStarts: lineContentStarts)
                }
                break
            }
            if indent.spaces <= 3, isThematicBreakLine(trimmed) { break }
            if indent.spaces <= 3, trimmed.first == "|" { break }

            let peeled = peelListMarkers(text, from: quote.offset)
            if peeled.peeledList {
                var contentCursor = peeled.cursor
                let taskLength = taskMarkerLength(text, from: contentCursor)
                contentCursor += taskLength
                let contentOffset = line.start + contentCursor
                lineContentStarts[line.start] = contentOffset
                return ActiveBlock(blockStart: contentOffset, lineContentStarts: lineContentStarts)
            }

            let contentOffset = line.start + quote.offset
            lineContentStarts[line.start] = contentOffset
            blockStart = contentOffset
            cursor = line.start
            isLast = false
        }

        return ActiveBlock(blockStart: blockStart, lineContentStarts: lineContentStarts)
    }

    private func headingMarkerLength(_ trimmed: [Character]) -> Int {
        var hashes = 0
        while hashes < trimmed.count, trimmed[hashes] == "#" { hashes += 1 }
        var length = hashes
        while length < trimmed.count, trimmed[length] == " " || trimmed[length] == "\t" {
            length += 1
        }
        return length
    }

    /// Length of a `[x] ` task prefix at `from`, or 0.
    private func taskMarkerLength(_ text: [Character], from: Int) -> Int {
        var index = from
        guard index < text.count, text[index] == "[" else { return 0 }
        index += 1
        guard index < text.count, text[index] == " " || text[index] == "x" || text[index] == "X"
        else { return 0 }
        index += 1
        guard index < text.count, text[index] == "]" else { return 0 }
        index += 1
        var length = index - from
        while index < text.count, text[index] == " " || text[index] == "\t" {
            index += 1
            length += 1
        }
        return length
    }

    // MARK: - Inline scanner

    private struct OpenInlineCode {
        var pos: Int
        var length: Int
        var contentStart: Int
    }

    private enum InlineEntryKind {
        case emphasis(Character)
        case link(image: Bool)
    }

    private struct InlineStackEntry {
        var kind: InlineEntryKind
        var count = 0
        var pos: Int
        var contentStart: Int
        var labelStart = 0
        var labelEnd: Int?
        var hasTailAfterBracket = false
    }

    private struct InlineScanState {
        var stack: [InlineStackEntry] = []
        var openCode: OpenInlineCode?
        var openHtmlPos: Int?
        var trailingBackslash = false
    }

    private struct DelimiterFlanking {
        var canOpen: Bool
        var canClose: Bool
        var beforeSpace: Bool
        var beforePunct: Bool
        var charBefore: Character?
    }

    private static let knownHTMLTags: Set<String> = [
        "a", "article", "b", "blockquote", "br", "code", "details", "div", "em", "h1", "h2",
        "h3", "h4", "h5", "h6", "i", "img", "li", "ol", "p", "pre", "section", "span",
        "strong", "summary", "table", "td", "th", "tr", "ul",
    ]

    private func stabilizeInlineBlock(
        _ source: [Character], blockStart: Int, lineContentStarts: [Int: Int]
    ) -> [Character] {
        if blockStart >= source.count { return source }
        var state = InlineScanState()
        var index: Int? = blockStart
        while let current = index, current < source.count {
            index = stepInlineScanner(
                source, current, blockStart: blockStart,
                lineContentStarts: lineContentStarts, state: &state)
        }
        let hasOpenState =
            state.openCode != nil || state.openHtmlPos != nil || !state.stack.isEmpty
            || state.trailingBackslash
        return hasOpenState ? unwindInlineState(source, state) : source
    }

    private func stepInlineScanner(
        _ source: [Character], _ index: Int, blockStart: Int,
        lineContentStarts: [Int: Int], state: inout InlineScanState
    ) -> Int? {
        let ch = source[index]
        if ch == "\n" { return lineContentStarts[index + 1] ?? index + 1 }
        if ch == "\\" {
            if index + 1 == source.count {
                state.trailingBackslash = true
                return nil
            }
            return index + (isAsciiPunctuation(source[index + 1]) ? 2 : 1)
        }
        if ch == "`" { return scanBacktickToken(source, index, &state) }
        if ch == "<" { return scanHTMLToken(source, index, &state) }
        if ch == "[" || (ch == "!" && index + 1 < source.count && source[index + 1] == "[") {
            return scanBracketToken(
                source, pos: index, image: ch == "!", blockStart: blockStart, stack: &state.stack)
        }
        if ch == "*" || ch == "_" || ch == "~" {
            return scanDelimiterRun(source, index, blockStart: blockStart, ch: ch, stack: &state.stack)
        }
        return index + 1
    }

    private func scanBacktickToken(
        _ source: [Character], _ index: Int, _ state: inout InlineScanState
    ) -> Int? {
        var runEnd = index
        while runEnd < source.count, source[runEnd] == "`" { runEnd += 1 }
        let length = runEnd - index
        if let close = findMatchingBacktickRun(source, from: runEnd, length: length) {
            return close + length
        }
        state.openCode = OpenInlineCode(pos: index, length: length, contentStart: runEnd)
        return nil
    }

    private func findMatchingBacktickRun(
        _ source: [Character], from: Int, length: Int
    ) -> Int? {
        var index = from
        while index < source.count {
            if source[index] == "`" {
                var end = index
                while end < source.count, source[end] == "`" { end += 1 }
                if end - index == length { return index }
                index = end
            } else {
                index += 1
            }
        }
        return nil
    }

    private func findMatchingBracket(_ source: [Character], openPos: Int) -> Int? {
        var depth = 1
        var index = openPos + 1
        while index < source.count {
            let ch = source[index]
            if ch == "\\", index + 1 < source.count {
                index += 2
                continue
            }
            if ch == "`" {
                var runEnd = index
                while runEnd < source.count, source[runEnd] == "`" { runEnd += 1 }
                let runLength = runEnd - index
                guard let closeCode = findMatchingBacktickRun(
                    source, from: runEnd, length: runLength)
                else { return nil }
                index = closeCode + runLength
                continue
            }
            if ch == "[" {
                depth += 1
            } else if ch == "]" {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return nil
    }

    private func findMatchingDestinationParen(_ source: [Character], openPos: Int) -> Int? {
        var depth = 0
        var quote: Character?
        var index = openPos
        while index < source.count {
            let ch = source[index]
            if ch == "\\", index + 1 < source.count {
                index += 2
                continue
            }
            if let activeQuote = quote {
                if ch == activeQuote { quote = nil }
                index += 1
                continue
            }
            if ch == "<" {
                quote = ">"
            } else if (ch == "\"" || ch == "'"), index > openPos,
                isWhitespaceChar(source[index - 1])
            {
                quote = ch
            } else if ch == "(" {
                depth += 1
            } else if ch == ")" {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return nil
    }

    private func scanBracketToken(
        _ source: [Character], pos: Int, image: Bool, blockStart: Int,
        stack: inout [InlineStackEntry]
    ) -> Int? {
        let bracketPos = image ? pos + 1 : pos
        let labelStart = bracketPos + 1
        if !image, isAsciiWordChar(pos > blockStart ? source[pos - 1] : nil) {
            return pos + 1
        }

        let closeBracket = findMatchingBracket(source, openPos: bracketPos)
        guard let closeBracket else {
            stack.append(
                InlineStackEntry(
                    kind: .link(image: image), pos: pos, contentStart: labelStart,
                    labelStart: labelStart))
            return image ? nil : labelStart
        }
        if closeBracket + 1 == source.count {
            if image || closeBracket > labelStart {
                stack.append(
                    InlineStackEntry(
                        kind: .link(image: image), pos: pos, contentStart: labelStart,
                        labelStart: labelStart, labelEnd: closeBracket))
            }
            return nil
        }

        let next = source[closeBracket + 1]
        if next == "(" || next == "[" {
            let closeTail: Int?
            if next == "(" {
                closeTail = findMatchingDestinationParen(source, openPos: closeBracket + 1)
            } else {
                closeTail = findMatchingBracket(source, openPos: closeBracket + 1)
            }
            if let closeTail { return closeTail + 1 }
            stack.append(
                InlineStackEntry(
                    kind: .link(image: image), pos: pos, contentStart: labelStart,
                    labelStart: labelStart, labelEnd: closeBracket, hasTailAfterBracket: true))
            return nil
        }
        return labelStart
    }

    private func scanHTMLToken(
        _ source: [Character], _ index: Int, _ state: inout InlineScanState
    ) -> Int? {
        if matches(source, index, "<!--") {
            if let close = find(source, "-->", from: index + 4) {
                return close + 3
            }
            state.openHtmlPos = index
            return nil
        }
        let tail = String(source[index...])
        if tail == "<!" || tail == "<!-" {
            state.openHtmlPos = index
            return nil
        }
        if let end = completeHTMLTagEnd(source, from: index) { return end }
        if isKnownHTMLTagPrefix(tail) {
            state.openHtmlPos = index
            return nil
        }
        return index + 1
    }

    private func matches(_ source: [Character], _ index: Int, _ text: String) -> Bool {
        let candidate = Array(text)
        guard index + candidate.count <= source.count else { return false }
        return Array(source[index..<(index + candidate.count)]) == candidate
    }

    private func find(_ source: [Character], _ text: String, from: Int) -> Int? {
        let needle = Array(text)
        guard !needle.isEmpty, from <= source.count - needle.count else { return nil }
        var index = from
        while index <= source.count - needle.count {
            if Array(source[index..<(index + needle.count)]) == needle { return index }
            index += 1
        }
        return nil
    }

    private func completeHTMLTagEnd(_ source: [Character], from index: Int) -> Int? {
        var cursor = index + 1
        guard cursor < source.count else { return nil }
        // Autolink: <scheme:rest>.
        if isASCIILetter(source[cursor]) {
            var schemeEnd = cursor
            while schemeEnd < source.count, isASCIILetter(source[schemeEnd]) || source[schemeEnd].isNumber
                || source[schemeEnd] == "+" || source[schemeEnd] == "." || source[schemeEnd] == "-"
            {
                schemeEnd += 1
            }
            if schemeEnd - cursor >= 2, schemeEnd < source.count, source[schemeEnd] == ":" {
                var end = schemeEnd + 1
                while end < source.count, source[end] != ">", source[end] != "<",
                    !isWhitespaceChar(source[end])
                {
                    end += 1
                }
                if end < source.count, source[end] == ">" { return end + 1 }
            }
        }
        // A tag: </?name ...> or </?name/>.
        if source[cursor] == "/" { cursor += 1 }
        guard cursor < source.count, isASCIILetter(source[cursor]) else { return nil }
        while cursor < source.count,
            isASCIILetter(source[cursor]) || source[cursor].isNumber || source[cursor] == "-"
        {
            cursor += 1
        }
        while cursor < source.count {
            if source[cursor] == ">" { return cursor + 1 }
            if source[cursor] == "<" { return nil }
            if source[cursor] == "/", cursor + 1 < source.count, source[cursor + 1] == ">" {
                return cursor + 2
            }
            cursor += 1
        }
        return nil
    }

    private func isKnownHTMLTagPrefix(_ fragment: String) -> Bool {
        if fragment.contains("\n") || fragment.contains(">") { return false }
        if fragment == "</" { return true }
        let chars = Array(fragment)
        guard chars.count >= 2, chars[0] == "<" else { return false }
        var index = 1
        var closing = false
        if index < chars.count, chars[index] == "/" {
            closing = true
            index += 1
        }
        guard index < chars.count, isASCIILetter(chars[index]) else { return false }
        var name = ""
        while index < chars.count, isASCIILetter(chars[index]) || chars[index].isNumber
            || chars[index] == "-"
        {
            name.append(chars[index])
            index += 1
        }
        let lower = name.lowercased()
        if Self.knownHTMLTags.contains(lower) { return true }
        if index == chars.count {
            if closing || lower.count >= 2 {
                return Self.knownHTMLTags.contains { $0.hasPrefix(lower) }
            }
        }
        return false
    }

    private func scanDelimiterRun(
        _ source: [Character], _ index: Int, blockStart: Int, ch: Character,
        stack: inout [InlineStackEntry]
    ) -> Int? {
        var runEnd = index
        while runEnd < source.count, source[runEnd] == ch { runEnd += 1 }
        let runLength = runEnd - index
        let flanking = computeDelimiterFlanking(
            source, index, runEnd: runEnd, blockStart: blockStart, ch: ch)

        if runEnd == source.count {
            scanTrailingDelimiterRun(
                index, runEnd: runEnd, ch: ch, flanking: flanking, stack: &stack)
            return nil
        }

        let remaining = flanking.canClose ? closeMatchingEmphasis(&stack, ch: ch, runLength: runLength) : runLength
        if flanking.canOpen, isValidOpenerRun(ch, count: remaining) {
            stack.append(
                InlineStackEntry(
                    kind: .emphasis(ch), count: remaining, pos: index + (runLength - remaining),
                    contentStart: runEnd))
        }
        return runEnd
    }

    private func measureFlankingNeighbors(
        _ source: [Character], _ index: Int, runEnd: Int, blockStart: Int
    ) -> (
        charBefore: Character?, charAfter: Character?, beforeSpace: Bool, afterSpace: Bool,
        beforePunct: Bool, afterPunct: Bool
    ) {
        let charBefore = index > blockStart ? source[index - 1] : nil
        let charAfter = runEnd < source.count ? source[runEnd] : nil
        let beforeSpace = isWhitespaceChar(charBefore)
        let afterSpace = isWhitespaceChar(charAfter)
        let beforePunct = !beforeSpace && isUnicodePunctuation(charBefore)
        let afterPunct = !afterSpace && isUnicodePunctuation(charAfter)
        return (charBefore, charAfter, beforeSpace, afterSpace, beforePunct, afterPunct)
    }

    private func computeDelimiterFlanking(
        _ source: [Character], _ index: Int, runEnd: Int, blockStart: Int, ch: Character
    ) -> DelimiterFlanking {
        let runLength = runEnd - index
        let neighbors = measureFlankingNeighbors(
            source, index, runEnd: runEnd, blockStart: blockStart)
        let leftFlanking =
            !neighbors.afterSpace
            && (!neighbors.afterPunct || neighbors.beforeSpace || neighbors.beforePunct)
        let rightFlanking =
            !neighbors.beforeSpace
            && (!neighbors.beforePunct || neighbors.afterSpace || neighbors.afterPunct)

        if ch == "*" {
            let intrawordSingleStar =
                runLength == 1 && isAsciiWordChar(neighbors.charBefore)
                && isAsciiWordChar(neighbors.charAfter)
            return DelimiterFlanking(
                canOpen: leftFlanking && !intrawordSingleStar, canClose: rightFlanking,
                beforeSpace: neighbors.beforeSpace, beforePunct: neighbors.beforePunct,
                charBefore: neighbors.charBefore)
        }
        if ch == "_" {
            return DelimiterFlanking(
                canOpen: leftFlanking && (!rightFlanking || neighbors.beforePunct),
                canClose: rightFlanking && (!leftFlanking || neighbors.afterPunct),
                beforeSpace: neighbors.beforeSpace, beforePunct: neighbors.beforePunct,
                charBefore: neighbors.charBefore)
        }
        return DelimiterFlanking(
            canOpen: runLength == 2 && !neighbors.afterSpace,
            canClose: runLength == 2 && !neighbors.beforeSpace,
            beforeSpace: neighbors.beforeSpace, beforePunct: neighbors.beforePunct,
            charBefore: neighbors.charBefore)
    }

    private func isValidOpenerRun(_ ch: Character, count: Int) -> Bool {
        ch == "~" ? count == 2 : count >= 1 && count <= 3
    }

    private func findMatchingEmphasisIndex(
        _ stack: [InlineStackEntry], _ ch: Character
    ) -> Int? {
        var index = stack.count - 1
        while index >= 0 {
            let entry = stack[index]
            if case .link = entry.kind { return nil }
            if case .emphasis(let marker) = entry.kind, marker == ch { return index }
            index -= 1
        }
        return nil
    }

    private func closeMatchingEmphasis(
        _ stack: inout [InlineStackEntry], ch: Character, runLength: Int
    ) -> Int {
        var remaining = runLength
        while remaining > 0 {
            guard let matchIndex = findMatchingEmphasisIndex(stack, ch) else { break }
            guard case .emphasis = stack[matchIndex].kind, ch != "~" || remaining >= 2 else {
                break
            }
            let used = ch == "~" ? 2 : min(remaining, stack[matchIndex].count)
            stack[matchIndex].count -= used
            remaining -= used
            if stack[matchIndex].count == 0 { stack.remove(at: matchIndex) }
        }
        return remaining
    }

    private func scanTrailingDelimiterRun(
        _ index: Int, runEnd: Int, ch: Character, flanking: DelimiterFlanking,
        stack: inout [InlineStackEntry]
    ) {
        let runLength = runEnd - index
        let matchIndex = findMatchingEmphasisIndex(stack, ch)
        if let matchIndex, !flanking.beforeSpace {
            let opener = stack[matchIndex]
            if runLength < opener.count,
                ch != "_" || !isAsciiWordChar(flanking.charBefore)
            {
                return
            }
            if runLength >= opener.count, flanking.canClose {
                let remaining = closeMatchingEmphasis(&stack, ch: ch, runLength: runLength)
                if isValidOpenerRun(ch, count: remaining),
                    ch != "_" || flanking.beforeSpace || flanking.beforePunct
                {
                    stack.append(
                        InlineStackEntry(
                            kind: .emphasis(ch), count: remaining, pos: runEnd - remaining,
                            contentStart: runEnd))
                }
                return
            }
        }
        if isValidOpenerRun(ch, count: runLength),
            flanking.beforeSpace || flanking.beforePunct
        {
            stack.append(
                InlineStackEntry(
                    kind: .emphasis(ch), count: runLength, pos: index, contentStart: runEnd))
        }
    }

    private func unwindInlineState(
        _ source: [Character], _ state: InlineScanState
    ) -> [Character] {
        var output = source
        let openCode = state.openCode
        let openHtmlPos = state.openHtmlPos

        if let openCode {
            var codeContent = Array(output[min(openCode.contentStart, output.count)...])
            if let partialClose = trailingBacktickRunLength(codeContent),
                partialClose < openCode.length
            {
                codeContent.removeLast(partialClose)
            }
            let trimmed = String(codeContent).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                output = Array(output[0..<min(openCode.pos, output.count)])
            } else {
                var rebuilt = Array(output[0..<min(openCode.contentStart, output.count)])
                rebuilt.append(contentsOf: codeContent)
                rebuilt.append(contentsOf: Array(repeating: "`", count: openCode.length))
                output = rebuilt
            }
        } else if let openHtmlPos {
            output = Array(output[0..<min(openHtmlPos, output.count)])
        } else if state.trailingBackslash {
            output = Array(output.dropLast())
        }

        var hasSyntheticCloser = openCode != nil && output.count > source.count
        var index = state.stack.count - 1
        while index >= 0 {
            let entry = state.stack[index]
            switch entry.kind {
            case .link(let image):
                let result = unwindLinkEntry(output, entry: entry, image: image)
                output = result.output
                hasSyntheticCloser = result.hasSyntheticCloser
            case .emphasis(let ch):
                if output.count <= entry.contentStart
                    || trimmedIsEmpty(output, from: entry.contentStart)
                {
                    output = Array(output[0..<min(entry.pos, output.count)])
                    hasSyntheticCloser = false
                } else {
                    if !hasSyntheticCloser {
                        output = stripPartialEmphasisCloser(output, entry: entry, ch: ch)
                        if trimmedIsEmpty(output, from: entry.contentStart) {
                            output = Array(output[0..<min(entry.pos, output.count)])
                            index -= 1
                            continue
                        }
                    }
                    output = closeEmphasisBeforeTrailingWhitespace(
                        output, closer: String(repeating: String(ch), count: entry.count))
                    hasSyntheticCloser = true
                }
            }
            index -= 1
        }
        return output
    }

    private func unwindLinkEntry(
        _ output: [Character], entry: InlineStackEntry, image: Bool
    ) -> (output: [Character], hasSyntheticCloser: Bool) {
        if image { return (Array(output[0..<min(entry.pos, output.count)]), false) }
        if let labelEnd = entry.labelEnd {
            let end = min(labelEnd, output.count)
            let start = min(entry.labelStart, end)
            let label = String(output[start..<end])
            if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (
                    entry.hasTailAfterBracket
                        ? Array(output[0..<min(entry.pos, output.count)]) : output,
                    false
                )
            }
            var result = Array(output[0..<end])
            result.append(contentsOf: Array("](\(Self.pendingLinkDestination))"))
            return (result, true)
        }
        let start = min(entry.labelStart, output.count)
        let label = String(output[start...])
        if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (Array(output[0..<min(entry.pos, output.count)]), false)
        }
        var result = output
        result.append(contentsOf: Array("](\(Self.pendingLinkDestination))"))
        return (result, true)
    }

    private func stripPartialEmphasisCloser(
        _ output: [Character], entry: InlineStackEntry, ch: Character
    ) -> [Character] {
        var partialCloseLength = 0
        while partialCloseLength < entry.count,
            output.count - 1 - partialCloseLength >= entry.contentStart,
            output[output.count - 1 - partialCloseLength] == ch
        {
            partialCloseLength += 1
        }
        if partialCloseLength == 0 || partialCloseLength >= entry.count
            || isWhitespaceChar(output[output.count - 1 - partialCloseLength])
            || output[output.count - 1 - partialCloseLength] == "\\"
        {
            return output
        }
        return Array(output[0..<(output.count - partialCloseLength)])
    }

    private func closeEmphasisBeforeTrailingWhitespace(
        _ output: [Character], closer: String
    ) -> [Character] {
        var split = output.count
        while split > 0 {
            let ch = output[split - 1]
            if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
                split -= 1
                continue
            }
            if ch == ">" {
                var lineStart = split
                while lineStart > 0, output[lineStart - 1] != "\n" { lineStart -= 1 }
                let tail = Array(output[lineStart..<split])
                if tail.allSatisfy({ $0 == " " || $0 == "\t" || $0 == ">" }) {
                    split = lineStart
                    continue
                }
            }
            break
        }
        var result = Array(output[0..<split])
        result.append(contentsOf: Array(closer))
        result.append(contentsOf: output[split...])
        return result
    }

    private func trimmedIsEmpty(_ output: [Character], from: Int) -> Bool {
        guard from < output.count else { return true }
        return String(output[from...]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func trailingBacktickRunLength(_ chars: [Character]) -> Int? {
        var count = 0
        var index = chars.count - 1
        while index >= 0, chars[index] == "`" {
            count += 1
            index -= 1
        }
        return count > 0 ? count : nil
    }

    // MARK: - Character predicates

    private func isWhitespaceChar(_ ch: Character?) -> Bool {
        guard let ch else { return true }
        return ch == " " || ch == "\t" || ch == "\n" || ch == "\r"
    }

    private func isASCIILetter(_ ch: Character) -> Bool {
        guard let value = ch.asciiValue else { return false }
        return (value >= 0x41 && value <= 0x5A) || (value >= 0x61 && value <= 0x7A)
    }

    private func isAsciiPunctuation(_ ch: Character) -> Bool {
        guard let value = ch.asciiValue else { return false }
        return (value >= 0x21 && value <= 0x2F) || (value >= 0x3A && value <= 0x40)
            || (value >= 0x5B && value <= 0x60) || (value >= 0x7B && value <= 0x7E)
    }

    private func isUnicodePunctuation(_ ch: Character?) -> Bool {
        guard let ch else { return false }
        if isAsciiPunctuation(ch) { return true }
        return ch.isPunctuation || ch.isSymbol
    }

    private func isAsciiWordChar(_ ch: Character?) -> Bool {
        guard let ch, let value = ch.asciiValue else { return false }
        return (value >= 0x30 && value <= 0x39) || (value >= 0x41 && value <= 0x5A)
            || (value >= 0x61 && value <= 0x7A) || value == 0x5F
    }
}
