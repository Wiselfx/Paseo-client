#if canImport(UIKit)
import PaseoProtocol
import SwiftUI
import UIKit

/// One row of the host's message queue. The label truncates; the icon keeps its size beside it.
/// Upstream 6fffbb8c18 `packages/app/src/composer/queue/track.tsx` (QueueRow).
struct HostQueueRow: View {
    let row: HostQueuePresentation.Row
    let onEdit: () -> Void
    let onSendNow: () -> Void
    let onRemove: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                if let label = row.label {
                    HStack(spacing: Space.xs) {
                        icon
                        Text(label)
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.tertiaryInk)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                if !row.preview.isEmpty {
                    Text(row.preview)
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
                if let attachments = row.attachmentLabel {
                    metaLine(symbol: "paperclip", text: attachments)
                }
                if let switchLabel = row.switchLabel {
                    metaLine(symbol: "arrow.left.arrow.right", text: switchLabel)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 10)
        .contentShape(.rect)
    }

    @ViewBuilder private var icon: some View {
        switch row.icon {
        case .agent?:
            Image(systemName: "cpu")
                .font(.glyph(.small, weight: .medium))
                .foregroundStyle(Palette.tertiaryInk)
                .fixedSize()
                .accessibilityHidden(true)
        case .changeRequest?:
            Image(systemName: "arrow.triangle.pull")
                .font(.glyph(.small, weight: .medium))
                .foregroundStyle(Palette.tertiaryInk)
                .fixedSize()
                .accessibilityHidden(true)
        case nil:
            EmptyView()
        }
    }

    private func metaLine(symbol: String, text: String) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: symbol)
                .font(.glyph(.small, weight: .medium))
                .foregroundStyle(Palette.tertiaryInk)
                .fixedSize()
                .accessibilityHidden(true)
            Text(text)
                .font(.paseo(.caption))
                .foregroundStyle(Palette.tertiaryInk)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var actions: some View {
        HStack(spacing: ComposerMetrics.controlFrameSpacing) {
            if row.canEdit {
                actionButton("Edit queued message", symbol: "pencil") {
                    Haptics.light()
                    onEdit()
                }
            }
            actionButton("Send queued message now", symbol: "arrow.up", action: onSendNow)
            actionButton("Cancel queued message", symbol: "xmark", action: onRemove)
        }
        .disabled(row.disabled)
    }

    private func actionButton(
        _ label: String, symbol: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.composerSecondaryControl)
                .foregroundStyle(Palette.secondaryInk)
                .composerDisc(id: "composer.queue.\(symbol)", fill: .clear)
        }
        .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(label)
        .accessibilityValue(row.preview)
    }
}
#endif
