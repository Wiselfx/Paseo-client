#if canImport(UIKit)
import Foundation
import SwiftUI
import UIKit
import PaseoStore

// MARK: - Diff line model

/// Flattens a file's hunks into renderable sections with old/new line numbers and measures the
/// content width once. Built off the main actor for large files; the result is plain values.
enum DiffModel {
    enum RowKind: Sendable {
        case hunkHeader
        case context
        case add
        case remove
    }

    /// The whitespace filter: a hunk whose changed lines all match on trimmed content carries
    /// no real change (indent moves). Mixed hunks stay.
    static func skipHunkForWhitespace(_ hunk: DiffHunk) -> Bool {
        let adds = hunk.lines.compactMap { $0.type == .add ? $0.content : nil }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let removes = hunk.lines.compactMap { $0.type == .remove ? $0.content : nil }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return !adds.isEmpty && adds.count == removes.count && adds.sorted() == removes.sorted()
    }

    struct Row: Identifiable, Equatable, Sendable {
        let id: Int
        let old: String
        let new: String
        let sign: String
        let kind: RowKind
        let text: String
        /// Where a review comment would anchor; nil for hunk header rows.
        var anchor: LineAnchor? = nil
        /// Syntax token runs from the host's highlighter, when it coloured this line. The host
        /// sends semantic roles (`keyword`, `string`, …); the client owns the colours.
        var tokens: [DiffHighlightToken]? = nil
    }

    /// `render` off the caller's actor, for large files. `@concurrent` ties the work to the
    /// calling task, so cancelling the build (leaving the screen, toggling Hide whitespace)
    /// stops it instead of leaving it to run to completion.
    @concurrent nonisolated static func renderOffMain(
        file: ParsedDiffFile, hideWhitespace: Bool, unitWidth: CGFloat,
        captionAdvance: CGFloat, layout: DiffLayout
    ) async -> DiffRender {
        render(
            file: file, hideWhitespace: hideWhitespace, unitWidth: unitWidth,
            captionAdvance: captionAdvance, layout: layout)
    }

    /// Builds the sections and the width once. Non-isolated, so `renderOffMain` can run it off
    /// the main actor.
    ///
    /// `unitWidth` is the `.code` advance and `captionAdvance` the `.codeCaption` advance, both
    /// measured at the effective Dynamic Type and Code size. The line-number gutter is sized from
    /// the caption advance (the face the numbers draw in), and the sign column from the code
    /// advance, so neither truncates when the text grows.
    nonisolated static func render(
        file: ParsedDiffFile, hideWhitespace: Bool, unitWidth: CGFloat,
        captionAdvance: CGFloat = 7, layout: DiffLayout
    ) -> DiffRender {
        var sections: [DiffSection] = []
        var nextId = 0
        var maxLine = 0
        var longest = 0

        for (hunkIndex, hunk) in file.hunks.enumerated() {
            // A cancelled build's result is discarded; stop walking the rest of the hunks.
            if Task.isCancelled { break }
            // Client-side whitespace filter: skip hunks whose changed lines all match on
            // trimmed content (indent moves). Mixed hunks stay.
            if hideWhitespace, skipHunkForWhitespace(hunk) {
                continue
            }
            var oldLine = hunk.oldStart
            var newLine = hunk.newStart
            var rows: [Row] = []
            var headerText = "@@ -\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount) @@"
            var skippedFirstHeader = false

            for line in hunk.lines {
                switch line.type {
                case .header:
                    // The first embedded header is the pinned section header; anything after it
                    // stays as a row so no diff text is lost.
                    if !skippedFirstHeader {
                        headerText = line.content
                        skippedFirstHeader = true
                    } else {
                        rows.append(
                            Row(
                                id: nextId, old: "", new: "", sign: "", kind: .hunkHeader,
                                text: line.content))
                        nextId += 1
                    }
                case .context, .unknown:
                    rows.append(
                        Row(
                            id: nextId, old: "\(oldLine)", new: "\(newLine)", sign: " ",
                            kind: .context, text: line.content,
                            anchor: LineAnchor(side: .new, line: newLine), tokens: line.tokens))
                    nextId += 1
                    maxLine = max(maxLine, oldLine, newLine)
                    longest = max(longest, line.content.count)
                    oldLine += 1
                    newLine += 1
                case .add:
                    rows.append(
                        Row(
                            id: nextId, old: "", new: "\(newLine)", sign: "+",
                            kind: .add, text: line.content,
                            anchor: LineAnchor(side: .new, line: newLine), tokens: line.tokens))
                    nextId += 1
                    maxLine = max(maxLine, newLine)
                    longest = max(longest, line.content.count)
                    newLine += 1
                case .remove:
                    rows.append(
                        Row(
                            id: nextId, old: "\(oldLine)", new: "", sign: "-",
                            kind: .remove, text: line.content,
                            anchor: LineAnchor(side: .old, line: oldLine), tokens: line.tokens))
                    nextId += 1
                    maxLine = max(maxLine, oldLine)
                    longest = max(longest, line.content.count)
                    oldLine += 1
                }
            }
            sections.append(DiffSection(hunk: hunkIndex, header: headerText, rows: rows))
        }

        let digits = max(2, String(max(maxLine, 1)).count)
        // Measured, not guessed: the number draws in `.codeCaption` and the sign in `.code`, so
        // both columns follow Dynamic Type and the Code size step instead of clipping.
        let gutter = CGFloat(digits) * captionAdvance + Space.xs
        let signWidth = unitWidth + Space.xs
        switch layout {
        case .unified:
            let gutters: CGFloat = gutter * 2 + Space.sm + signWidth + Space.lg * 2
            let totalWidth = max(280, gutters + unitWidth * CGFloat(longest))
            return DiffRender(
                layout: .unified, sections: sections, splitSections: [],
                totalWidth: totalWidth, gutterWidth: gutter,
                splitLeftWidth: 0, splitRightWidth: 0)
        case .split:
            let split = splitSections(from: sections)
            // One line-number gutter, the sign column and padding per side. Two characters of
            // slack keep a line that just fits from truncating.
            let splitGutters = gutter + signWidth + Space.xs + Space.sm * 2
            let leftWidth = max(
                170, splitGutters + unitWidth * CGFloat(max(split.leftLongest + 2, 1)))
            let rightWidth = max(
                170, splitGutters + unitWidth * CGFloat(max(split.rightLongest + 2, 1)))
            return DiffRender(
                layout: .split, sections: [], splitSections: split.sections,
                totalWidth: leftWidth + 1 + rightWidth, gutterWidth: gutter,
                splitLeftWidth: leftWidth, splitRightWidth: rightWidth)
        }
    }

    // MARK: - Split layout

    /// Pairs removals and additions by index and duplicates context rows on both sides, the same
    /// walk as upstream's `buildSplitDiffRows` (`packages/app/src/utils/diff-layout.ts`). Also
    /// returns the longest content per side, for the column widths.
    private nonisolated static func splitSections(
        from sections: [DiffSection]
    ) -> (sections: [DiffSplitSection], leftLongest: Int, rightLongest: Int) {
        var built: [DiffSplitSection] = []
        var nextId = 0
        var leftLongest = 0
        var rightLongest = 0

        for section in sections {
            var rows: [DiffSplitRow] = []
            var removals: [Row] = []
            var additions: [Row] = []

            func appendPair(_ left: DiffSplitCell?, _ right: DiffSplitCell?) {
                if let left { leftLongest = max(leftLongest, left.text.count) }
                if let right { rightLongest = max(rightLongest, right.text.count) }
                rows.append(DiffSplitRow(id: nextId, left: left, right: right))
                nextId += 1
            }

            // Replacements run as one block: pair the first removal with the first addition, and
            // so on, leaving blanks where one side runs out.
            func flush() {
                let count = max(removals.count, additions.count)
                for index in 0..<count {
                    let removal = index < removals.count ? removals[index] : nil
                    let addition = index < additions.count ? additions[index] : nil
                    appendPair(
                        removal.flatMap { leftCell($0) },
                        addition.flatMap { rightCell($0) })
                }
                removals.removeAll(keepingCapacity: true)
                additions.removeAll(keepingCapacity: true)
            }

            for row in section.rows {
                switch row.kind {
                case .remove:
                    removals.append(row)
                case .add:
                    additions.append(row)
                case .context:
                    flush()
                    appendPair(leftCell(row), rightCell(row))
                case .hunkHeader:
                    flush()
                    rows.append(
                        DiffSplitRow(id: nextId, header: row.text, left: nil, right: nil))
                    nextId += 1
                }
            }
            flush()
            built.append(
                DiffSplitSection(
                    hunk: section.hunk, header: section.header, rows: rows,
                    sourceLineCount: section.rows.count))
        }
        return (built, leftLongest, rightLongest)
    }

    /// The old side of a row: removals and the old half of a context line.
    private nonisolated static func leftCell(_ row: Row) -> DiffSplitCell? {
        switch row.kind {
        case .add, .hunkHeader:
            return nil
        case .remove:
            return DiffSplitCell(
                number: row.old, sign: row.sign, kind: .remove, text: row.text,
                anchor: row.anchor, tokens: row.tokens)
        case .context:
            return DiffSplitCell(
                number: row.old, sign: row.sign, kind: .context, text: row.text,
                anchor: Int(row.old).map { LineAnchor(side: .old, line: $0) },
                tokens: row.tokens)
        }
    }

    /// The new side of a row: additions and the new half of a context line.
    private nonisolated static func rightCell(_ row: Row) -> DiffSplitCell? {
        switch row.kind {
        case .remove, .hunkHeader:
            return nil
        case .add, .context:
            return DiffSplitCell(
                number: row.new, sign: row.sign, kind: row.kind, text: row.text,
                anchor: row.anchor, tokens: row.tokens)
        }
    }
}
#endif
