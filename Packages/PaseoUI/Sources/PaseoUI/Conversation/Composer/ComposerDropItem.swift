#if canImport(UIKit)
import CoreTransferable
import Foundation

/// What a drop onto the composer carries: a workspace file dragged from the app's own Files tree.
/// The row drags its workspace-relative path as a `String` (M17), and upstream's file-tree drag
/// attaches a `workspace_file` pill for it rather than typing the path.
struct ComposerDropItem: Transferable, Sendable {
    enum Content: Sendable {
        case path(String)
    }

    let content: Content

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (path: String) in
            ComposerDropItem(content: .path(path))
        })
    }
}
#endif
