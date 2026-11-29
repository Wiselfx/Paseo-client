#if canImport(UIKit)
import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PaseoStore

/// A structured attachment pill: a forge issue/change request ("#42" and the kind word), the
/// workspace review ("Review" and its comment count), or a workspace file (name and relative
/// path, upstream's `workspace_file` pill).
struct AttachmentForgePill: View {
    let item: ComposerAttachmentItem
    let attachment: AgentAttachment

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.glyph(.regular, weight: .light))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.fileName)
                    .font(.paseo(.caption, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: 110, alignment: .leading)
                Text(Self.subtitle(attachment))
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.tertiaryInk)
                    .lineLimit(1)
                    .frame(maxWidth: 110, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .background(Palette.panel, in: .rect(cornerRadius: Radius.md))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md).strokeBorder(Palette.cardBorder, lineWidth: 1)
        }
    }

    private var symbol: String {
        if attachment.workspaceFilePath != nil { return "doc.text" }
        return switch attachment {
        case .forgeChangeRequest: "arrow.triangle.branch"
        case .forgeIssue: "exclamationmark.circle"
        case .review: "text.bubble"
        default: "doc"
        }
    }

    /// The second line: the workspace path for a file (upstream's subtitle), else the kind word.
    static func subtitle(_ attachment: AgentAttachment) -> String {
        attachment.workspaceFilePath ?? kindWord(attachment)
    }

    /// "Pull request", "Merge request", "Issue" or "N comments": under the title, and in the
    /// pill's spoken label. The review subtitle is upstream's `message.attachments.comments*`.
    static func kindWord(_ attachment: AgentAttachment) -> String {
        if attachment.workspaceFilePath != nil { return "Workspace file" }
        return switch attachment {
        case .forgeChangeRequest(let forge):
            forge.forge?.lowercased() == "gitlab" ? "Merge request" : "Pull request"
        case .forgeIssue: "Issue"
        case .review(let review):
            review.comments.count == 1 ? "1 comment" : "\(review.comments.count) comments"
        default: "Attachment"
        }
    }
}
#endif
