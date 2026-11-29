#if canImport(UIKit)
import Foundation

/// A one-shot request to show a file in the workspace panel, from a `?open=file:` deep link.
/// A fresh `id` per request keeps two links to the same path distinct, and a stale request never
/// re-applies because the panel only reacts when the value changes.
struct WorkspacePanelFileRequest: Equatable {
    let id = UUID()
    let path: String
}
#endif
