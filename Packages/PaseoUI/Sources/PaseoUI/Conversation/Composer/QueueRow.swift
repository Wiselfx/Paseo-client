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
            Button {
                Haptics.light()
                onEdit()
            } label: {
                Image(systemName: "pencil")
                    .font(.glyph(.small, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: ComposerMetrics.controlSize, height: ComposerMetrics.controlSize)
                    .composerControlProbe("composer.queue.edit.visual")
                    .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
                    .contentShape(.rect)
                    .composerControlProbe("composer.queue.edit.hit")
            }
            .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
            .accessibilityLabel("Edit queued message")
            Button {
                onSendNow()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.glyph(.small, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: ComposerMetrics.controlSize, height: ComposerMetrics.controlSize)
                    .composerControlProbe("composer.queue.send.visual")
                    .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
                    .contentShape(.rect)
                    .composerControlProbe("composer.queue.send.hit")
            }
            .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
            .accessibilityLabel("Send queued message now")
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 10)
        .contentShape(.rect)
    }
}
#endif
