#if canImport(UIKit)
import Foundation
import SwiftUI

/// A listing's screenshots in a horizontal strip, between the header and the overview, as upstream's
/// `MediaStrip` does. Videos are filtered out by `PluginDirectory.images`; hidden when there are none.
struct PluginMediaStrip: View {
    let urls: [String]

    var body: some View {
        if !urls.isEmpty {
            Section {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.sm) {
                        ForEach(urls, id: \.self) { url in
                            media(url)
                        }
                    }
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.sm)
                }
                .scrollIndicators(.hidden)
                .panelRow()
            }
        }
    }

    @ViewBuilder private func media(_ url: String) -> some View {
        if let url = URL(string: url) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Palette.chip
                }
            }
            .frame(width: 180, height: 112)
            .clipShape(.rect(cornerRadius: Radius.md))
        }
    }
}
#endif
