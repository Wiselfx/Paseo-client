#if canImport(UIKit)
import SwiftUI
import UIKit

/// A change request's CI as one glyph, plus its one-word outcome when the display preference
/// asks for it. The word is the outcome ("passed", "failed", "running"), never the noun; a tick
/// on its own has no subject, which is why icon-and-text is the default.
struct SidebarCheckBadge: View {
    let summary: SidebarCheckSummary
    let showsLabel: Bool

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.paseo(.caption2, weight: .semibold))
                .foregroundStyle(tint)
            if showsLabel {
                Text(verbatim: label)
                    .font(.paseo(.codeSmall))
                    .foregroundStyle(tint)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleLabel)
    }

    private var symbol: String {
        switch summary.state {
        case .passed: "checkmark.circle"
        case .failed: "xmark.circle"
        case .running: "clock"
        }
    }

    private var tint: Color {
        switch summary.state {
        case .passed: Palette.successInk
        case .failed: Palette.failureInk
        case .running: Palette.warning
        }
    }

    private var label: String {
        switch summary.state {
        case .passed: String(localized: "passed", bundle: #bundle)
        case .failed: String(localized: "failed", bundle: #bundle)
        case .running: String(localized: "running", bundle: #bundle)
        }
    }

    private var accessibleLabel: String {
        switch summary.state {
        case .passed: String(localized: "Checks passed", bundle: #bundle)
        case .failed: String(localized: "Checks failed", bundle: #bundle)
        case .running: String(localized: "Checks running", bundle: #bundle)
        }
    }
}
#endif
