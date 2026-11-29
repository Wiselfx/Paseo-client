#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// One diff line, tinted by its kind. `wrap` lets a long line wrap instead of scrolling sideways.
///
/// Syntax colours win over word-level emphasis, matching upstream's `DiffLineRow`: a supported
/// language shows its tokens, an unsupported one (or one over the highlighter's cap) keeps the
/// changed words on a stronger tint.
struct DiffLineRow: View {
    let line: ClaudeDiffLine
    let wrap: Bool

    var body: some View {
        content
            .font(.paseo(.codeSmall))
            .foregroundStyle(line.kind == .header ? Palette.tertiaryInk : Palette.ink)
            .fixedSize(horizontal: !wrap, vertical: true)
            .padding(.horizontal, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
    }

    private var content: Text {
        if let syntax = line.syntax, !syntax.characters.isEmpty {
            return Text(syntax)
        }
        if let segments = line.segments, !segments.isEmpty {
            return Text(emphasized(segments))
        }
        return Text(line.text.isEmpty ? " " : line.text)
    }

    /// The sign stays outside the changed runs, as upstream renders the prefix separately. Only
    /// the changed words get a background; everything else keeps the line's colour.
    private func emphasized(_ segments: [ClaudeDiffSegment]) -> AttributedString {
        var out = AttributedString(line.text.first.map { String($0) } ?? "")
        let changed =
            line.kind == .removed
            ? Palette.failureInk.opacity(0.35)
            : Palette.successInk.opacity(0.4)
        for segment in segments {
            var part = AttributedString(segment.text)
            if segment.changed { part.backgroundColor = changed }
            out += part
        }
        return out.characters.isEmpty ? AttributedString(" ") : out
    }

    private var background: Color {
        switch line.kind {
        case .added: Palette.diffAdded
        case .removed: Palette.diffRemoved
        case .context, .header: .clear
        }
    }
}
#endif
