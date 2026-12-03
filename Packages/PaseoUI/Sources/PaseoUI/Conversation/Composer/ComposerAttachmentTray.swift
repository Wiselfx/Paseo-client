#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The horizontal tray of attachment pills above the field. The upload's progress is not read
/// here: each pill hands the `ConversationUpload` to its ring, so a chunk landing re-runs the ring,
/// not the tray and not the composer.
struct ComposerAttachmentTray: View {
    let items: [ComposerAttachmentItem]
    /// The channel the tray's uploads ride: the conversation's, or the session's in a draft.
    let uploads: ConversationUpload?
    let onRemove: (UUID) -> Void
    let onRetry: (UUID) -> Void
    let onTapImage: (UIImage) -> Void
    /// Opens the workspace's Changes page to edit a review pill's comments. Also works in a
    /// draft, whose review pill mirrors the same workspace scope.
    let onOpenReview: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(items) { item in
                    ComposerAttachmentPill(
                        item: item,
                        uploads: uploads,
                        onRemove: { onRemove(item.id) },
                        onRetry: { onRetry(item.id) },
                        onTapImage: onTapImage,
                        onOpenReview: onOpenReview)
                    // A pill lands and leaves in place: opacity, plus a small scale under full
                    // motion. The card animates its height with `settle` in `ComposerView`.
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                }
            }
            .padding(.vertical, 2)
            .padding(.horizontal, 1)
        }
        .scrollIndicators(.hidden)
    }
}
#endif
