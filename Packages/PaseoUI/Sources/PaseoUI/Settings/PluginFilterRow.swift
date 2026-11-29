#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// The category and sort menus. Both are `Picker`s inside a `Menu`, so VoiceOver reads the chosen
/// value and the menu marks it.
struct PluginFilterRow: View {
    let index: PluginRegistryIndex
    @Binding var category: String
    @Binding var sort: PluginDirectorySort

    private var categoryLabel: String {
        category == PluginDirectory.allCategories
            ? "All categories"
            : PluginDirectory.categoryLabel(index, slug: category)
    }

    private var sortLabel: String {
        switch sort {
        case .popular: "Most installed"
        case .recent: "Recently updated"
        case .name: "Name"
        }
    }

    var body: some View {
        Section {
            HStack(spacing: Space.sm) {
                Menu {
                    Picker("Category", selection: $category) {
                        Text("All categories").tag(PluginDirectory.allCategories)
                        ForEach(index.categories) { entry in
                            Text(entry.label).tag(entry.slug)
                        }
                    }
                } label: {
                    PluginFilterLabel(title: "Category", value: categoryLabel)
                }
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(PluginDirectorySort.allCases) { option in
                            Text(label(option)).tag(option)
                        }
                    }
                } label: {
                    PluginFilterLabel(title: "Sort", value: sortLabel)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.sm)
            .panelRow()
        }
    }

    private func label(_ option: PluginDirectorySort) -> String {
        switch option {
        case .popular: "Most installed"
        case .recent: "Recently updated"
        case .name: "Name"
        }
    }
}
#endif
