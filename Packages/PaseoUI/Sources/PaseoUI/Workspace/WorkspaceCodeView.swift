#if canImport(UIKit)
import Foundation
import ImageIO
import PaseoStore
import SwiftUI
import UniformTypeIdentifiers
import UIKit

// MARK: - Code view

/// A file's text, monospaced, with the syntax theme in force, a line-number gutter, horizontal
/// scroll for long lines and selection. Files over 500 lines render lazy line rows; smaller files
/// keep one selectable `Text`, as before.
///
/// A line target (RC22) or an active find (RC27) switches to the row layout even for a short
/// file, because only a row can be scrolled to and highlighted.
struct WorkspaceCodeView: View, Equatable {
    /// R-2: the viewer re-runs for toasts, reveal and copy state; an unchanged document (same text, same
    /// highlighting) skips this body and the whole-file `AttributedString` it builds.
    nonisolated static func == (lhs: WorkspaceCodeView, rhs: WorkspaceCodeView) -> Bool {
        lhs.text == rhs.text && lhs.highlighted == rhs.highlighted
            && lhs.lineTarget == rhs.lineTarget && lhs.findHighlight == rhs.findHighlight
            && lhs.keepsRows == rhs.keepsRows
    }

    /// The plain source, kept for the copy path and for the long-file rows.
    let text: String
    /// The highlighted whole document; nil for long files (highlighter cap) and raw source.
    let highlighted: AttributedString?
    /// The document split once, not per body.
    let lines: [String]
    /// A line or line range a file link named. Revealed once the rows exist.
    var lineTarget: FileLineTarget? = nil
    /// The active find query and its current match; nil when Find is closed.
    var findHighlight: FileFindHighlight? = nil
    /// Keep the row layout after Find closes, so closing does not throw away the scroll offset.
    var keepsRows = false

    static let fontSize: CGFloat = 12
    private static let lineSpacing: CGFloat = 6  // 12 + 6 = 18 pt lines

    private var isLong: Bool { lines.count > 500 }

    /// Digits of the widest line number, at least two.
    private var gutterDigits: Int { max(2, String(max(lines.count, 1)).count) }

    var body: some View {
        if lineTarget != nil || findHighlight != nil || keepsRows {
            targetedContent
        } else if isLong {
            longContent
        } else {
            shortContent
        }
    }

    private var shortContent: some View {
        ScrollView(.vertical) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Space.md) {
                    // Same font and pitch on both sides: each content line box is exactly one gutter row.
                    Gutter(count: lines.count)
                    Text(highlighted ?? AttributedString(text))
                        .font(.paseo(.codeSmall))
                        .lineSpacing(Self.lineSpacing)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: true)
                }
                .padding(Space.md)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .scrollBounceBehavior(.basedOnSize)
        .codeTypeScale()
    }

    /// One two-axis scroll view: a horizontal scroll ancestor would make the stack lay out every
    /// row, so the lines scroll both ways from the same view.
    private var longContent: some View {
        ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.enumerated(), id: \.offset) { index, line in
                        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                            CodeLineNumber(
                                number: index + 1, digits: gutterDigits, font: .paseo(.codeCaption))
                            Text(line.isEmpty ? " " : line)
                                .font(.paseo(.codeSmall))
                                .foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, 1.5)
                    }
                }
                .padding(.vertical, Space.sm)
        }
        .scrollBounceBehavior(.basedOnSize)
        .codeTypeScale()
    }

    /// Rows the reader can be taken to: a file link's line range (RC22) or the find current
    /// match (RC27). The same row shape as `longContent`, with a plate behind the named lines
    /// and a scroll reader that reveals them on appear and whenever the target changes.
    private var targetedContent: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.enumerated(), id: \.offset) { index, line in
                        let number = index + 1
                        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                            CodeLineNumber(
                                number: number, digits: gutterDigits, font: .paseo(.codeCaption))
                            Text(line.isEmpty ? " " : line)
                                .font(.paseo(.codeSmall))
                                .foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, 1.5)
                        .background(rowBackground(number))
                        .id(number)
                    }
                }
                .padding(.vertical, Space.sm)
                .textSelection(.enabled)
            }
            .scrollBounceBehavior(.basedOnSize)
            .codeTypeScale()
            .onAppear { revealTarget(proxy) }
            .onChange(of: lineTarget) { _, _ in revealTarget(proxy) }
            .onChange(of: findHighlight?.currentLine) { _, _ in revealTarget(proxy) }
        }
    }

    /// The line range a file link named, clamped to the document. Nil when the target is past
    /// the end (an empty or shorter file).
    private var targetLines: ClosedRange<Int>? {
        guard !lines.isEmpty, let lineTarget, lineTarget.start <= lines.count else { return nil }
        let start = max(1, lineTarget.start)
        let end = min(max(lineTarget.end ?? lineTarget.start, start), lines.count)
        return start...end
    }

    /// The plate behind one row: the current find match, any match line more faintly, and the
    /// file link's line range. The current match wins where they overlap.
    private func rowBackground(_ number: Int) -> Color {
        if let findHighlight {
            if findHighlight.currentLine == number { return Palette.chip }
            if findHighlight.matchLines.contains(number) { return Palette.chip.opacity(0.5) }
        }
        if let targetLines, targetLines.contains(number) { return Palette.chip }
        return .clear
    }

    /// Scroll the current find match into the middle, else the link's first line. Called from
    /// the scroll view's own lifecycle, after the rows have been laid out.
    private func revealTarget(_ proxy: ScrollViewProxy) {
        guard !lines.isEmpty else { return }
        let wanted = findHighlight?.currentLine ?? lineTarget?.start
        guard let wanted, wanted > 0 else { return }
        proxy.scrollTo(min(wanted, lines.count), anchor: .center)
    }

    private struct Gutter: View {
        let count: Int

        var body: some View {
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(1...max(count, 1), id: \.self) { number in
                    CodeLineNumber(number: number, digits: digits, font: .paseo(.codeSmall))
                }
            }
            .accessibilityHidden(true)
        }

        /// Digits of the widest line number, at least two.
        private var digits: Int { max(2, String(count).count) }
    }
}
#endif
