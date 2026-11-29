#if canImport(UIKit)
import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PaseoStore

struct ComposerAttachmentItem: Identifiable {
    let id = UUID()
    var fileName: String
    var mimeType: String
    var byteCount: Int
    var data: Data
    /// Pre-downscaled thumbnail for images (nil for files).
    var thumbnail: UIImage?
    var phase: ComposerAttachmentPhase = .pending
    /// Set on the workspace review pill: the draft scope it mirrors. It identifies the pill
    /// across syncs, lets a send clear the drafts and lets a remove suppress this content.
    var reviewDraftKey: WorkspaceReviewDraftKey? = nil

    var isImage: Bool { thumbnail != nil }

    /// A forge issue/change request as a tray item: no bytes and no upload, so it rides straight
    /// to the send/create request as a structured attachment. Shared by the picker's store and
    /// the new-agent draft tray.
    static func forge(_ attachment: AgentAttachment) -> ComposerAttachmentItem {
        let (fileName, mimeType): (String, String)
        switch attachment {
        case .forgeChangeRequest(let forge):
            fileName = "#\(forge.number)"
            mimeType = forge.mimeType
        case .forgeIssue(let forge):
            fileName = "#\(forge.number)"
            mimeType = forge.mimeType
        default:
            fileName = "Attachment"
            mimeType = "application/octet-stream"
        }
        return ComposerAttachmentItem(
            fileName: fileName, mimeType: mimeType, byteCount: 0, data: Data(),
            thumbnail: nil, phase: .attached(attachment))
    }
}
#endif
