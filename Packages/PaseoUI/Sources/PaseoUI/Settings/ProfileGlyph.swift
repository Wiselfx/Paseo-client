#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// How a profile is drawn everywhere it appears: the chosen icon, else the provider's mark, else
/// a plain star. Mirrors upstream's `AgentProfileGlyph` fallback chain.
struct ProfileGlyph: View {
    let icon: String?
    let provider: String?
    let catalog: AgentControlStore?

    var body: some View {
        Group {
            if let resolved = ProfileIcon.resolve(icon) {
                Image(systemName: resolved.symbol)
                    .font(.glyph(.regular))
            } else if let provider, !provider.isEmpty {
                if let entry = catalog?.provider(provider) {
                    ProviderGlyph(label: entry.label ?? provider, iconSvg: entry.iconSvg)
                } else {
                    Text(monogram(provider))
                        .font(.paseo(.caption2, weight: .semibold))
                }
            } else {
                Image(systemName: "star")
                    .font(.glyph(.regular))
            }
        }
        .foregroundStyle(Palette.secondaryInk)
        .frame(width: 30, height: 30)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityHidden(true)
    }

    /// "Claude" → "Cl", "openai/codex" → "Co", like `ProviderGlyph`.
    private func monogram(_ provider: String) -> String {
        let letters = provider.trimmingCharacters(in: .whitespacesAndNewlines)
            .drop { !$0.isLetter }
        guard let first = letters.first else { return "?" }
        return String(first).uppercased() + String(letters.dropFirst().prefix(1)).lowercased()
    }
}
#endif
