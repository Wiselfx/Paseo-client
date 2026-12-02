#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The ordered actions a `paseo-file:` link offers, built from its resolved target and the
/// viewer-facing display path (workspace-relative, with any line suffix already removed).
/// A directory offers Reveal and Copy path; a file also opens and shares.
///
/// Only a trailing separator marks a directory (cb5bcb5a60). A missing extension is not a
/// directory signal: `Makefile` and `LICENSE` are files, while `docs/v1.2/` is written with the
/// slash. This matches upstream's written-link kind, which opens on what the link says and then
/// settles on the daemon lookup; we have no synchronous lookup here, so a directory written
/// without its slash is treated as a file and Share reports that it could not be shared.
struct FileLinkMenuModel: Equatable {
    let target: FilePathLinks.Target
    /// The workspace-relative path the actions act on, without its line suffix.
    let path: String
    let isDirectory: Bool
    let actions: [FileLinkAction]

    init(target: FilePathLinks.Target, displayPath: String) {
        let (path, _) = FilePathLinks.split(displayPath)
        self.target = target
        self.path = path
        self.isDirectory = path.hasSuffix("/") || path.hasSuffix("\\")
        self.actions = self.isDirectory
            ? [.reveal, .copyPath]
            : [.open, .reveal, .copyPath, .share]
    }

    /// The text-item menu the `UITextView` link path shows for this file link.
    @MainActor
    func menu(richActions: RichActions?, toast: ToastCenter?) -> UIMenu {
        UIMenu(
            children: actions.map { action in
                UIAction(title: action.title, image: UIImage(systemName: action.systemImage)) { _ in
                    perform(action, richActions: richActions, toast: toast)
                }
            })
    }

    @MainActor
    private func perform(_ action: FileLinkAction, richActions: RichActions?, toast: ToastCenter?) {
        switch action {
        case .open:
            richActions?.openFile(path)
        case .reveal:
            richActions?.revealFileInFiles(path)
        case .copyPath:
            // `RichActions.copyText` writes the pasteboard and taps the copy haptic only, so the
            // toast below is the single confirmation (no double toast).
            if let richActions {
                richActions.copyText(path)
            } else {
                Clipboard.copy(path)
                Haptics.light()
            }
            toast?.show("Path copied")
        case .share:
            richActions?.shareFile(path)
        }
    }
}
#endif
