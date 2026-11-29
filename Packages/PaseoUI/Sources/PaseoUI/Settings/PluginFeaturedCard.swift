#if canImport(UIKit)
import Foundation
import PaseoProtocol
import PaseoStore
import SwiftUI

/// A featured listing: its first image, icon, name, description and install count.
struct PluginFeaturedCard: View {
    let listing: PluginListing
    let language: String

    private var text: (name: String, description: String) {
        PluginDirectory.text(listing, language: language)
    }

    private var meta: String {
        var parts = [PluginDirectory.author(listing)]
        if let installs = listing.installs { parts.append(PluginDirectory.installsLabel(installs)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationLink(value: SettingsRoute.pluginListing(listing.id)) {
            VStack(alignment: .leading, spacing: 0) {
                media
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        PluginIconTile(listing: listing, size: 32)
                        Text(text.name)
                            .font(.paseo(.body, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                    }
                    Text(text.description)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(2)
                    Text(meta)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.md)
            }
            .frame(width: 240, alignment: .leading)
            .background(Palette.panel, in: .rect(cornerRadius: Radius.md))
            .clipShape(.rect(cornerRadius: Radius.md))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md)
                    .strokeBorder(Palette.cardBorder, lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: Radius.md))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([text.name, text.description, meta].joined(separator: ". "))
    }

    @ViewBuilder private var media: some View {
        if let image = PluginDirectory.images(listing).first, let url = URL(string: image) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Palette.chip
                }
            }
            .frame(height: 96)
            .frame(maxWidth: .infinity)
            .clipped()
        }
    }
}
#endif
