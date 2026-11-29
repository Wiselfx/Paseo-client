#if canImport(UIKit)
import SwiftUI

/// Source view without another decode: reuses the highlighted model when it is this text.
///
/// A line target from a file link (RC22) is handed straight to the code view, which reveals it.
struct FileSourceCode: View {
    let text: String
    let render: FileRenderModel?
    /// The line or line range a file link named; revealed when the rows appear.
    var lineTarget: FileLineTarget? = nil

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
            lineTarget: lineTarget
        )
        .equatable()
    }
}
#endif
