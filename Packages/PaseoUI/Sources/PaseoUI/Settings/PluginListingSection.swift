#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// The filtered directory in pages: the registry has hundreds of listings, and rendering them all
/// makes typing in search lag. A new query, category or sort starts again at the first page.
struct PluginListingSection: View {
    let index: PluginRegistryIndex
    let query: String
    let category: String
    let sort: PluginDirectorySort
    let language: String
    @Binding var visibleLimit: Int

    private var listings: [PluginListing] {
        PluginDirectory.filtered(
            index, query: query, category: category, sort: sort, language: language)
    }

    private var shown: [PluginListing] {
        Array(listings.prefix(visibleLimit))
    }

    private var title: String {
        category == PluginDirectory.allCategories
            ? "All plugins"
            : PluginDirectory.categoryLabel(index, slug: category)
    }

    var body: some View {
        Section {
            if shown.isEmpty {
                EmptyState(title: "No plugins match")
                    .frame(minHeight: 160)
                    .panelRow(Palette.background)
            } else {
                ForEach(shown) { listing in
                    PluginListingRow(listing: listing, language: language)
                }
                if listings.count > visibleLimit {
                    Button {
                        visibleLimit += PluginGalleryPage.pageSize
                    } label: {
                        Text("Show more")
                            .frame(maxWidth: .infinity, minHeight: Metrics.hitSize)
                    }
                    .panelRow(Palette.background)
                }
            }
        } header: {
            PageSectionHeader(title)
        }
    }
}
#endif
