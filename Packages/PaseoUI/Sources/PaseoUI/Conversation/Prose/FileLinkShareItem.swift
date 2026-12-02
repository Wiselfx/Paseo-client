#if canImport(UIKit)
import Foundation

/// A file already written to disk for the share sheet. The file viewer shares through the same
/// `ActivityView`; this carries the display name too.
struct FileLinkShareItem: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
}
#endif
