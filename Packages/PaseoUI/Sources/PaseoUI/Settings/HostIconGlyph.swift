#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A host's device glyph in its identity colour (or muted when the host has no colour).
/// Upstream `HostIconGlyph` (`hosts/host-icon-glyph.tsx`).
struct HostIconGlyph: View {
    let icon: HostIcon
    var color: HostColor = .none
    var size: GlyphSize = .regular

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: icon.symbolName)
            .font(.glyph(size, weight: .regular))
            .foregroundStyle(color.hostForeground(scheme: scheme))
            // The picker row names the icon in text; VoiceOver should read that, once.
            .accessibilityHidden(true)
    }
}
#endif
