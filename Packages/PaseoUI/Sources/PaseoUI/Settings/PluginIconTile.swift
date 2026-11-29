#if canImport(UIKit)
import Foundation
import PaseoProtocol
import PaseoStore
import SwiftUI

/// A listing's icon, or its initial on a neutral tile when it has none (or the image cannot load).
struct PluginIconTile: View {
    let listing: PluginListing
    var size: CGFloat = 40

    private var initial: String {
        PluginDirectory.text(listing, language: "en").name.first
            .map { String($0).uppercased() } ?? "?"
    }

    var body: some View {
        content
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: Radius.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Palette.cardBorder, lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        if let icon = listing.icon, let url = URL(string: icon) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Palette.chip
            Text(initial)
                .font(.paseo(.callout, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
        }
    }
}
#endif
