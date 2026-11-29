#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A provider's model rows with a search field pinned below them, shared by the live agent's model
/// page and the draft's so both filter and rank the catalogue the same way.
///
/// The field sits in the thumb zone and never takes focus by itself, matching upstream's compact
/// picker, whose model search is a `SheetSearchDock` in the sheet's footer
/// (`packages/app/src/composer/agent-controls/agent-settings-drawer.tsx`,
/// `packages/app/src/components/mobile-model-page.tsx`). Filtering matches label, id, provider
/// label and description; see `ModelPickerSearch` for the ranking.
struct ModelPickerList: View {
    let models: [AgentModelDefinition]
    let selectedId: String?
    let isLoading: Bool
    /// The page's provider name, part of each row's search fields as upstream includes it.
    let providerLabel: String?
    /// A quiet line under the rows; the live sheet explains that ids are provider-defined.
    var note: String? = nil
    let onPick: (String) -> Void

    @State private var query = ""

    private var results: [AgentModelDefinition] {
        ModelPickerSearch.ranked(models, providerLabel: providerLabel, query: query)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: Space.md) {
                    if models.isEmpty {
                        VStack(spacing: Space.sm) {
                            if isLoading { ProgressView().controlSize(.small) }
                            Text(
                                isLoading
                                    ? "Loading models from this provider…"
                                    : "No models reported by this provider"
                            )
                            .font(.paseo(.callout))
                            .foregroundStyle(Palette.secondaryInk)
                        }
                        .padding(.top, Space.xxl)
                    } else if results.isEmpty {
                        VStack(spacing: Space.sm) {
                            Image(systemName: "magnifyingglass")
                                .font(.glyph(.large, weight: .light))
                                .foregroundStyle(Palette.secondaryInk)
                                .accessibilityHidden(true)
                            Text("No models match \"\(trimmedQuery)\"")
                                .font(.paseo(.callout))
                                .foregroundStyle(Palette.secondaryInk)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, Space.xxl)
                        .padding(.horizontal, Space.lg)
                    } else {
                        RowGroup {
                            ForEach(results.enumerated(), id: \.element.id) { index, model in
                                ListRow(
                                    title: model.label,
                                    subtitle: model.description,
                                    accessory: selectedId == model.id
                                        ? ListRow.Accessory.checkmark(true)
                                        : (model.isDefault == true
                                            ? ListRow.Accessory.badge("Default")
                                            : ListRow.Accessory.none)
                                ) {
                                    onPick(model.id)
                                }
                                if index < results.count - 1 { RowDivider() }
                            }
                        }
                        .padding(.horizontal, Space.lg)
                        if let note {
                            Text(note)
                                .font(.paseo(.footnote))
                                .foregroundStyle(Palette.secondaryInk)
                                .padding(.horizontal, Space.lg)
                        }
                    }
                }
            }
            // Upstream's compact model page dismisses on drag (`KEYBOARD_DISMISS_MODE`), so a
            // filtered list scrolls without leaving the keyboard up.
            .scrollDismissesKeyboard(.immediately)
            ModelPickerSearchField(text: $query)
        }
    }
}
#endif
