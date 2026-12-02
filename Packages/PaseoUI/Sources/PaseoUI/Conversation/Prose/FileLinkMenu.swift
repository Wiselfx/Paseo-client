#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The ordered actions a `paseo-file:` link offers, built from its resolved target and the
/// viewer-facing display path (workspace-relative, with any line suffix already removed).
/// A directory offers Reveal and Copy path; a file adds Share.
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
        let extensionless = (path as NSString).pathExtension.isEmpty
        self.isDirectory = target.line == nil && (extensionless || path.hasSuffix("/"))
        self.actions = self.isDirectory ? [.reveal, .copyPath] : [.reveal, .copyPath, .share]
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
        case .reveal:
            richActions?.revealFileInFiles(path)
        case .copyPath:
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
