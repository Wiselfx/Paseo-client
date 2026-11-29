#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// One directory listing: icon, name, description and the author / install count line. The whole
/// row pushes the listing's page.
struct PluginListingRow: View {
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
            HStack(spacing: Space.md) {
                PluginIconTile(listing: listing, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.name)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(text.description)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                    Text(meta)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: Metrics.hitSize)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .panelRow()
    }
}
#endif
