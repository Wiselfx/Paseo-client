#if canImport(UIKit)
import SwiftUI
import UIKit

/// A card's source view: the code in a capped, selectable scroll view and a Copy source button.
/// Copy goes through `RichActions` when the transcript provided it, else straight to the
/// pasteboard.
struct RichSourcePanel: View {
    let code: String
    /// The code's text role: `.codeCaption` for the web and SVG cards, `.codeSmall` for diagrams.
    var role: TextRole = .codeCaption
    /// The capped preview and its note, computed once per view value: a minified SVG or HTML
    /// can be hundreds of kilobytes on one line, and laying all of it out on the main actor
    /// hitches the toggle.
    private let previewText: String
    private let previewNote: String?

    init(code: String, role: TextRole = .codeCaption) {
        self.code = code
        self.role = role
        let capped = Self.capped(code)
        previewText = capped.text
        previewNote = capped.note
    }

    /// The first `RichMetrics.sourceRenderLineLimit` lines (and at most
    /// `sourceRenderCharacterLimit` characters, for a minified one-liner), with a note when
    /// anything was left out. Copying always copies the whole source (`code` is unchanged).
    static func capped(_ code: String) -> (text: String, note: String?) {
        let characterLimit = RichMetrics.sourceRenderCharacterLimit
        let clipped: String
        var note: String?
        if code.count > characterLimit {
            clipped = String(code.prefix(characterLimit))
            note = "Showing the first \(PaseoFormat.integer(characterLimit)) characters"
        } else {
            clipped = code
        }
        let lineLimit = RichMetrics.sourceRenderLineLimit
        let lines = clipped.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > lineLimit else { return (clipped, note) }
        return (
            lines.prefix(lineLimit).joined(separator: "\n"),
            note.map { _ in
                "Showing the first \(PaseoFormat.integer(lineLimit)) lines of the first \(PaseoFormat.integer(characterLimit)) characters"
            } ?? "Showing \(PaseoFormat.integer(lineLimit)) of \(PaseoFormat.integer(lines.count)) lines"
        )
    }

    @Environment(\.richActions) private var richActions
    @Environment(\.toast) private var toast
    /// Bumped on a pasteboard copy (no `RichActions`): the copy haptic, once per tap.
    @State private var copyTaps = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ScrollView {
                // Wrapping (not clipping) is the source view's contract: a long line must
                // never disappear at the card's right edge.
                Text(previewText)
                    .font(.paseo(role))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: Metrics.sourcePreviewMaxHeight)
            if let previewNote {
                Text(previewNote)
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.secondaryInk)
            }
            HStack {
                Spacer(minLength: 0)
                Button(action: copySource) {
                    Label("Copy source", systemImage: "doc.on.doc")
                        .font(.paseo(.caption, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                        .frame(minHeight: Metrics.hitSize)
                        .contentShape(.rect)
                }
                .buttonStyle(.paseoPress)
            }
        }
        .paseoFeedback(.light, trigger: copyTaps)
    }

    private func copySource() {
        if let richActions {
            richActions.copyText(code)
        } else {
            UIPasteboard.general.string = code
            copyTaps += 1
        }
        toast?.show("Source copied", systemImage: "checkmark")
    }
}
#endif
