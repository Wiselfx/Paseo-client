#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import UIKit

extension ChatController {
    // MARK: Attachments

    var trayItems: [ComposerAttachmentItem] {
        attachmentStore.items(for: store.agentId)
    }

    /// Hands the image to the tray: the pill appears at once in its `.decoding` phase while the
    /// decode/resize/encode pass runs off main (§6). A decode failure lands on the pill, retryable.
    func attachImageData(_ data: Data, fileName: String) {
        attachmentStore.addImage(
            data: data, fileName: fileName, to: store.agentId, store: store)
    }

    /// Attaches files picked in Files. Each pill appears at once in the `.decoding` phase (which
    /// also holds Send) and its bytes are read off the main actor
    /// (`ComposerAttachmentStore.addFile`): `Data(contentsOf:)` here froze the composer for the
    /// length of the read, which for an iCloud file is a download.
    func attachFileURLs(_ urls: [URL]) {
        for url in urls {
            attachmentStore.addFile(url: url, to: store.agentId, store: store)
        }
    }

    func retryAttachment(_ itemId: UUID) {
        attachmentStore.retry(itemId, in: store.agentId, store: store)
    }

    func removeAttachment(_ itemId: UUID) {
        attachmentStore.remove(itemId, from: store.agentId, store: store)
    }

}
#endif
