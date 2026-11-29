#if canImport(UIKit)
import UniformTypeIdentifiers
import UIKit

/// The one way the app writes the pasteboard.
enum Clipboard {
    @MainActor static func copy(_ text: String) {
        UIPasteboard.general.string = text
    }

    /// Writes both flavors of a Markdown reply, the way upstream's
    /// `writeMarkdownToRichClipboard` does: `text/plain` is the markdown source (so a
    /// shell or editor pastes what the agent wrote), and `text/html` is its rendered
    /// form (so a rich target pastes formatted text). One pasteboard item carries both,
    /// so a target picks the flavor it understands.
    @MainActor static func copyMarkdown(_ markdown: String) {
        let item: [String: Any] = [
            UTType.utf8PlainText.identifier: markdown,
            UTType.html.identifier: MarkdownClipboardHTML.document(markdown),
        ]
        UIPasteboard.general.items = [item]
    }

    /// Copy and confirm through the shell's toast, when there is one.
    @MainActor static func copy(_ text: String, toast: ToastCenter?) {
        copy(text)
        toast?.show("Copied")
    }
}
#endif
