#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// Every featured listing in a swipeable row, in the maintainer's order.
struct PluginFeaturedSection: View {
    let index: PluginRegistryIndex
    let language: String

    var body: some View {
        Section {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Space.md) {
                    ForEach(PluginDirectory.featured(index)) { listing in
                        PluginFeaturedCard(listing: listing, language: language)
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.sm)
            }
            .scrollIndicators(.hidden)
            .panelRow()
        } header: {
            PageSectionHeader("Featured")
        }
    }
}
#endif
