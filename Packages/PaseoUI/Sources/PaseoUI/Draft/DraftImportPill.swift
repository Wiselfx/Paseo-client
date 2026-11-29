#if canImport(UIKit)
import SwiftUI

/// The draft composer's way into Import session: a quiet outline pill above the composer, so an
/// existing CLI session is one tap away instead of buried in the workspace header menu.
///
/// Upstream `packages/app/src/composer/draft/import-pill.tsx` (a 32 pt capsule, muted label and
/// `Import` glyph) and its row in `workspace-tab.tsx`: leading-aligned above the composer, hidden
/// while the draft is creating its agent. The pill is shown only when the daemon can import at all.
struct DraftImportPill: View {
    let onPress: () -> Void

    var body: some View {
        Button(action: onPress) {
            Label("Import session", systemImage: "square.and.arrow.down")
                .labelStyle(.titleAndIcon)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
                .padding(.horizontal, Space.md)
                .frame(minHeight: 32)
                .background(Palette.panel, in: .capsule)
                .overlay { Capsule().strokeBorder(Palette.cardBorder, lineWidth: 1) }
                // The capsule stays 32 pt; the tap target around it is 44.
                .frame(minHeight: ComposerMetrics.hitSize)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("draft.importSession")
    }
}
#endif
