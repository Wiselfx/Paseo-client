#if canImport(UIKit)
import Foundation

/// One action in a chat file link's long-press menu (cb5bcb5a60).
enum FileLinkAction: String, CaseIterable, Identifiable, Sendable {
    case open
    case reveal
    case copyPath
    case share

    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: "Open"
        case .reveal: "Reveal in Files"
        case .copyPath: "Copy path"
        case .share: "Share"
        }
    }

    var systemImage: String {
        switch self {
        case .open: "doc.text"
        case .reveal: "folder"
        case .copyPath: "doc.on.doc"
        case .share: "square.and.arrow.up"
        }
    }
}
#endif
