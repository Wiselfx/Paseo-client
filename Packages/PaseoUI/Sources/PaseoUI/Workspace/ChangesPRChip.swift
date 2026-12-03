#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The header's PR badge: number and state, with a checks glyph while open. Opens the PR.
struct ChangesPRChip: View {
    let badge: PullRequestBadge

    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tint = self.tint
        Button {
            if let url = URL(string: badge.url), !badge.url.isEmpty {
                openURL(url)
            }
        } label: {
            HStack(spacing: Space.xs) {
                if badge.isOpen {
                    // Glyph, not colour alone: the checks outcome reads without colour.
                    Image(systemName: checksSymbol)
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(checksTint)
                }
                Text(label)
                    .font(.paseo(.caption, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .foregroundStyle(tint)
            .background(tint.opacity(0.14), in: .capsule)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PaseoCardButtonStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(accessibilityLabel)
    }

    private var tint: Color {
        if badge.isDraft, badge.isOpen { return Palette.secondaryInk }
        if badge.isMerged { return Palette.unread }
        if badge.isOpen { return Palette.successInk }
        return Palette.tertiaryInk
    }

    private var checksTint: Color {
        switch badge.checks {
        case .passing: Palette.successInk
        case .failing: Palette.failureInk
        case .pending: Palette.warning
        case .none, .unknown: Palette.secondaryInk
        }
    }

    private var checksSymbol: String {
        switch badge.checks {
        case .passing: "checkmark.circle.fill"
        case .failing: "xmark.circle.fill"
        case .pending: "clock.fill"
        case .none, .unknown: "circle"
        }
    }

    /// The visible number plus the checks outcome, so VoiceOver hears what the colour says.
    private var accessibilityLabel: String {
        let base = "Pull request \(label)"
        guard badge.isOpen else { return base }
        switch badge.checks {
        case .passing: return "\(base), checks passing"
        case .failing: return "\(base), checks failing"
        case .pending: return "\(base), checks pending"
        case .none, .unknown: return base
        }
    }

    private var label: String {
        let number = badge.number.map { "#\($0)" } ?? "PR"
        if badge.isDraft, badge.isOpen { return "\(number) · Draft" }
        if badge.isMerged { return "\(number) · Merged" }
        if badge.isOpen { return number }
        return "\(number) · Closed"
    }
}
#endif
