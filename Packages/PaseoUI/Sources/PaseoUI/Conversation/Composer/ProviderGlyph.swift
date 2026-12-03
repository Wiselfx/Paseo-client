#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The provider's mark in the model chip's leading edge. The host catalogue carries per-provider
/// brand SVGs (`ProviderSnapshotEntry.iconSvg`); `ProviderIcon` parses the ones this renderer
/// understands and the shape fills them in ink (§0.1). Anything unparseable — a stroke-only icon,
/// an arc, a `text` glyph — keeps the two-letter monogram, so the chip never shows a hole and
/// still reads the same for every provider.
struct ProviderGlyph: View {
    let label: String
    /// The provider's `iconSvg`, when the catalogue entry carries one.
    var iconSvg: String?

    private let icon: ProviderIcon?
    /// The mark's slot, scaled with the text beside it so the monogram never outgrows its frame.
    @ScaledMetric(relativeTo: .caption2) private var glyphSize: CGFloat = 16

    @MainActor
    init(label: String, iconSvg: String? = nil) {
        self.label = label
        self.iconSvg = iconSvg
        self.icon = iconSvg.flatMap { Self.parsedIcon($0) }
    }

    /// Parsed marks by SVG source. `ProviderIcon.parse` is a full SVG scan, and the model chip
    /// builds this view three times per pass (its `ViewThatFits` candidates), on every pass of the
    /// composer's body; a view initializer does no such work. A source that does not parse is
    /// cached too, so it is not scanned again.
    @MainActor private static var parsedIcons: [String: ProviderIcon?] = [:]

    @MainActor private static func parsedIcon(_ svg: String) -> ProviderIcon? {
        if let cached = parsedIcons[svg] { return cached }
        let parsed = ProviderIcon.parse(svg)
        parsedIcons[svg] = parsed
        return parsed
    }

    var body: some View {
        if let icon {
            ProviderIconShape(icon: icon)
                .fill(Palette.secondaryInk)
                .frame(width: glyphSize, height: glyphSize)
                .accessibilityHidden(true)
        } else {
            monogramTile
        }
    }

    private var monogramTile: some View {
        Text(monogram)
            .font(.paseo(.caption2, weight: .semibold))
            .foregroundStyle(Palette.secondaryInk)
            .frame(width: glyphSize, height: glyphSize)
            .background(Palette.panel, in: .rect(cornerRadius: Radius.xs, style: .continuous))
            .accessibilityHidden(true)
    }

    /// "Claude" → "Cl", "openai/codex" → "Co".
    private var monogram: String {
        let letters = label.trimmingCharacters(in: .whitespacesAndNewlines)
            .drop { !$0.isLetter }
        guard let first = letters.first else { return "?" }
        return String(first).uppercased() + String(letters.dropFirst().prefix(1)).lowercased()
    }
}
#endif
