#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// One queued message.
struct QueueRow: View {
    let message: MessageQueue.QueuedMessage
    let onEdit: () -> Void
    let onSendNow: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Each edit tap is one light tick; the feedback rides the state change, not the action.
    @State private var editRequests = 0

    /// What the row says. A message queued with only attachments has no text, so the row names
    /// the first one instead of staying blank (upstream renders its `text` alone, which is empty
    /// for an attachment-only message, `composer/index.tsx:709-719`).
    private var title: String {
        guard message.text.isEmpty else { return message.text }
        guard let first = message.attachments.first else { return "" }
        let name: String =
            switch first {
            case .uploadedFile(let file): file.fileName
            case .forgeChangeRequest(let forge): "#\(forge.number)"
            case .forgeIssue(let forge): "#\(forge.number)"
            case .githubPullRequest(let forge): "#\(forge.number)"
            case .githubIssue(let forge): "#\(forge.number)"
            case .text, .review, .unknown: "Attachment"
            }
        let extra = message.attachments.count - 1
        return extra > 0 ? "\(name) +\(PaseoFormat.integer(extra))" : name
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock")
                .font(.glyph(.small, weight: .medium))
                .foregroundStyle(Palette.tertiaryInk)
            Text(title)
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            // The row's two actions share the composer's touch-frame rhythm: 44 pt frames that
            // touch, with the 36 pt slots (and their glyphs) one `controlSpacing` apart.
            HStack(spacing: ComposerMetrics.controlFrameSpacing) {
                Button {
                    editRequests += 1
                    onEdit()
                } label: {
                    Image(systemName: "pencil")
                        .font(.composerSecondaryControl)
                        .foregroundStyle(Palette.secondaryInk)
                        .composerDisc(id: "composer.queue.edit", fill: .clear)
                }
                .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
                .paseoFeedback(.light, trigger: editRequests)
                .accessibilityLabel("Edit queued message")
                Button {
                    onSendNow()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.composerSecondaryControl)
                        .foregroundStyle(Palette.secondaryInk)
                        .composerDisc(id: "composer.queue.send", fill: .clear)
                }
                .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
                .accessibilityLabel("Send queued message now")
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 10)
        .contentShape(.rect)
    }
}
#endif
