#if canImport(UIKit)
import SwiftUI

/// A Markdown file: the rendered document, or its source when the toggle says so.
struct FileMarkdownPreview: View {
    let render: FileRenderModel?
    let previewAsSource: Bool
    /// The file's size on the host, for the "too large to preview" message.
    let fileSize: Int
    /// The line a file link named (RC22), revealed when the source is shown.
    var lineTarget: FileLineTarget? = nil

    var body: some View {
        if render == nil {
            LoadingState()
        } else if let text = render?.text {
            if previewAsSource {
                FileSourceCode(text: text, render: render, lineTarget: lineTarget)
            } else if text.utf16.count > 200_000 {
                EmptyState(
                    systemImage: "doc.text", title: "File too large to preview",
                    message: "\(WorkspaceFileFormat.bytes(fileSize)) · Switch to Source.")
                    .padding(.horizontal, Space.xxxl)
            } else {
                FileMarkdownRenderedPreview(text: text)
            }
        } else {
            EmptyState(
                systemImage: "doc.text", title: "No content",
                message: "The host returned no text for this file.")
                .padding(.horizontal, Space.xxxl)
        }
    }
}
#endif
