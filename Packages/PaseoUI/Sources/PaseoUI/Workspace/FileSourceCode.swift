#if canImport(UIKit)
import SwiftUI

/// Source view without another decode: reuses the highlighted model when it is this text.
///
/// Also owns the in-file find session (RC27). A line target from a file link (RC22) is handed
/// straight to the code view, which reveals it.
struct FileSourceCode: View {
    let text: String
    let render: FileRenderModel?
    /// The line or line range a file link named; revealed when the rows appear.
    var lineTarget: FileLineTarget? = nil

    @State private var find = FileFindModel()
    @State private var isFinding = false
    /// Once Find has opened, the row layout stays, so closing it keeps the scroll position.
    @State private var usesRows = false
    @FocusState private var findFocused: Bool

    /// The model's text when the render is for this text, else the text itself.
    private var modelText: String {
        if let render, case .text(let modelText, _, _) = render.payload, modelText == text {
            return modelText
        }
        return text
    }

    private var highlighted: AttributedString? {
        if let render, case .text(let modelText, let highlighted, _) = render.payload,
            modelText == text
        {
            return highlighted
        }
        return nil
    }

    private var lines: [String] {
        if let render, case .text(let modelText, _, let lines) = render.payload,
            modelText == text
        {
            return lines
        }
        return text.splitLines()
    }

    var body: some View {
        WorkspaceCodeView(
            text: modelText,
            highlighted: highlighted,
            lines: lines,
            lineTarget: lineTarget,
            findHighlight: isFinding ? find.highlight : nil,
            keepsRows: usesRows
        )
        .equatable()
        .overlay(alignment: .top) {
            if isFinding {
                FileFindBar(model: find, onClose: closeFind, focused: $findFocused)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isFinding {
                findButton
            }
        }
        .onAppear { find.reload(lines: lines) }
        .onChange(of: text) { _, _ in find.reload(lines: lines) }
    }

    private var findButton: some View {
        Button {
            usesRows = true
            isFinding = true
            findFocused = true
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 40, height: 40)
                .background(Palette.panel, in: .circle)
                .overlay {
                    Circle().strokeBorder(Palette.tertiaryInk.opacity(0.2))
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .padding(Space.md)
        .accessibilityLabel("Find in file")
        .accessibilityIdentifier("fileFind.open")
    }

    private func closeFind() {
        isFinding = false
        findFocused = false
    }
}
#endif
