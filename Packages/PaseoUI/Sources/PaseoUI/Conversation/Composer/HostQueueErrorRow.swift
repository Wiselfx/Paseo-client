#if canImport(UIKit)
import SwiftUI
import UIKit

/// The queue could not be loaded: say so and offer a retry. Upstream 6fffbb8c18
/// `packages/app/src/composer/queue/track.tsx` (`loadFailed` / `retry`).
struct HostQueueErrorRow: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "exclamationmark.triangle")
                .font(.glyph(.small, weight: .medium))
                .foregroundStyle(Palette.tertiaryInk)
                .fixedSize()
                .accessibilityHidden(true)
            Text(message.isEmpty ? "Couldn't load the queue" : message)
                .font(.paseo(.caption))
                .foregroundStyle(Palette.tertiaryInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.sm)
            Button("Retry", action: onRetry)
                .font(.paseo(.caption))
                .foregroundStyle(Palette.accentInk)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
    }
}
#endif
