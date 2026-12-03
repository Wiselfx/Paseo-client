#if canImport(UIKit)
import Foundation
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
    ///
    /// The HTML is rendered off the main actor: a long reply would otherwise stall the
    /// app for the whole parse inside the copy tap.
    @MainActor static func copyMarkdown(_ markdown: String) async {
        let html = await Task.detached { MarkdownClipboardHTML.document(markdown) }.value
        let item: [String: Any] = [
            UTType.utf8PlainText.identifier: markdown,
            UTType.html.identifier: html,
        ]
        UIPasteboard.general.items = [item]
    }

    /// Copies a value that must not sync to other devices or outlive a short window (an id, a
    /// secret): local-only, expiring after two minutes.
    @MainActor static func copySensitive(_ text: String, now: Date = .now) {
        let item: [String: Any] = [UTType.utf8PlainText.identifier: text]
        UIPasteboard.general.setItems(
            [item],
            options: [.localOnly: true, .expirationDate: now.addingTimeInterval(120)])
    }

    /// Copy and confirm through the shell's toast, when there is one.
    @MainActor static func copy(_ text: String, toast: ToastCenter?) {
        copy(text)
        toast?.show("Copied")
    }
}
#endif
