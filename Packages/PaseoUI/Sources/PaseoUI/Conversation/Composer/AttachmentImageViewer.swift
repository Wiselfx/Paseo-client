#if canImport(UIKit)
import SwiftUI
import UIKit

/// The full-screen viewer for a tapped attachment. It is the app's one viewer — `MediaViewerView`
/// — so an attachment zooms, pinches, swipes and shares exactly like a chat image, instead of a
/// second, minimal black screen.
struct AttachmentImageViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @Namespace private var zoom

    var body: some View {
        MediaViewerView(
            items: [
                MediaViewerItem(
                    id: "composer-attachment",
                    thumbnail: image,
                    fullSource: nil,
                    fileName: "Attachment",
                    alt: "Attached image",
                    filePath: nil)
            ],
            sourceID: "composer-attachment",
            namespace: zoom,
            onClose: { dismiss() },
            selection: .constant(0))
    }
}
#endif
