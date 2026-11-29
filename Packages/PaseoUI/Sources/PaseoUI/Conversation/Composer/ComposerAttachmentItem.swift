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
}
#endif
