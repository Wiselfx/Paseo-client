#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One commit ahead of base: the commit lane, subject, short sha and age.
struct ChangesCommitRow: View {
    let commit: CheckoutCommit
    let isFirst: Bool
    let isLast: Bool
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                // Reserves the lane column; the node itself is drawn in the overlay so it can
                // span the row's padding and join the neighbouring rows' rails.
                Color.clear
                    .frame(width: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(commit.subject)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(commit.shortSha)
                            .font(.paseo(.codeCaption))
                            .foregroundStyle(Palette.secondaryInk)
                        Text("· \(age)")
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.tertiaryInk)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.glyph(.small, weight: .medium))
                    .foregroundStyle(Palette.tertiaryInk)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, 9)
            .contentShape(.rect)
            .overlay(alignment: .leading) {
                ChangesCommitGraphNode(
                    isOnBase: commit.isOnBase ?? false,
                    isOnRemote: commit.isOnRemote,
                    isFirst: isFirst,
                    isLast: isLast
                )
                .padding(.leading, Space.lg)
                .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Commit \(commit.shortSha), \(commit.subject)")
    }

    private var age: String {
        guard let date = PaseoDate.parse(commit.authorDate) else { return "" }
        return PaseoFormat.relative(date)
    }
}
#endif
