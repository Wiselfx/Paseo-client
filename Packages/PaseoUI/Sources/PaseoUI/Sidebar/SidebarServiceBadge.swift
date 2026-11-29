#if canImport(UIKit)
import SwiftUI
import UIKit

/// A running service, named. It is the one meta item whose text is arbitrary, so it shrinks
/// first; an unhealthy service turns the whole item danger, glyph and name together.
struct SidebarServiceBadge: View {
    let summary: SidebarServiceSummary

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "globe")
                .font(.paseo(.caption2))
                .foregroundStyle(tint)
            Text(summary.name)
                .font(.paseo(.codeSmall))
                .foregroundStyle(tint)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleLabel)
    }

    private var tint: Color { summary.unhealthy ? Palette.failureInk : Palette.successInk }

    private var accessibleLabel: String {
        summary.unhealthy
            ? String(localized: "Service \(summary.name) unhealthy", bundle: #bundle)
            : String(localized: "Service \(summary.name) running", bundle: #bundle)
    }
}
#endif
