#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The full-screen viewer for an image tapped inside a sentence — the same `MediaViewerView`
/// the image cards use, so zoom, share and the chrome look identical everywhere.
struct InlineProseImageViewer: View {
    let item: InlineProseImage
    /// The screen's one transition namespace, shared with the sheets and the cards that can
    /// register a source (`ChatSheets.artifactZoom`).
    let namespace: Namespace.ID
    let onClose: () -> Void

    private var source: String {
        item.markdown.source.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isRemote: Bool {
        let lower = source.lowercased()
        return ["http://", "https://", "data:", "blob:"].contains { lower.hasPrefix($0) }
    }

    private var fileName: String {
        let base = isRemote
            ? URL(string: source)?.lastPathComponent
            : (source as NSString).lastPathComponent
        guard let base, !base.isEmpty else { return "image" }
        return base
    }

    var body: some View {
        ZStack {
            MediaViewerView(
                items: [
                    MediaViewerItem(
                        id: "inline:\(source)",
                        thumbnail: item.uiImage,
                        fullSource: isRemote
                            ? MediaPipeline.target(for: source).map(MediaSource.remote) : nil,
                        fileName: fileName,
                        alt: item.markdown.alt.isEmpty ? fileName : item.markdown.alt,
                        filePath: isRemote ? nil : source)
                ],
                sourceID: "inline:\(source)",
                namespace: namespace,
                onClose: onClose,
                selection: .constant(0))
            // The pager keeps the items it was built with, so rebuild it once the pixels land.
            .id(item.uiImage != nil)
            // A workspace image now presents before its read lands; this covers the gap. It
            // waits 0.3 s, so a cache hit (pixels set on the first frame) never flashes.
            if item.uiImage == nil, !isRemote {
                LoadingState()
                    .allowsHitTesting(false)
            }
        }
    }
}
#endif
