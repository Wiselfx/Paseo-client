#if canImport(UIKit)
import CoreTransferable
import Foundation

/// What a drop onto the composer carries:
///
/// - `.path`: a workspace file dragged from the app's own Files tree. The row drags its
///   workspace-relative path as a `String` (M17), and upstream's file-tree drag attaches a
///   `workspace_file` pill for it rather than typing the path.
/// - `.file`: a file dropped from another app (Files, Photos, Mail). Its URL is read where it
///   lands; raster images go through image handling and everything else through file upload,
///   as upstream's `composer/attachments/drop.ts` does.
/// - `.imageData`: image bytes with no file URL, which is how Photos can hand a dragged photo
///   over; it takes the same image path.
///
/// One `Transferable` for all three, because a view can carry only one drop destination: the URL
/// representation is tried first, so a dropped file is never mistaken for its path string.
struct ComposerDropItem: Transferable, Sendable {
    enum Content: Sendable {
        case path(String)
        case file(URL)
        /// An image dropped as bytes with no file URL (Photos hands one over this way).
        case imageData(Data)
    }

    let content: Content

    /// URL first, so a dropped file is never read as bytes; `String` before `Data`, so the file
    /// tree's own `String` drag stays a workspace path instead of being read as image bytes.
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in
            ComposerDropItem(content: .file(url))
        })
        ProxyRepresentation(importing: { (path: String) in
            ComposerDropItem(content: .path(path))
        })
        ProxyRepresentation(importing: { (data: Data) in
            ComposerDropItem(content: .imageData(data))
        })
    }
}
#endif
