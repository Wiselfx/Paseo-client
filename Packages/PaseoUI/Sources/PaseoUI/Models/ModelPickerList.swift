#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A provider's model rows with a search field pinned below them, shared by the live agent's model
/// page and the draft's so both filter and rank the catalogue the same way.
///
/// The field sits in the thumb zone and never takes focus by itself, as upstream's compact picker
/// does. Filtering matches label, id and description; see `ModelPickerSearch` for the ranking.
struct ModelPickerList: View {
    let models: [AgentModelDefinition]
    let selectedId: String?
    let isLoading: Bool
    /// A quiet line under the rows; the live sheet explains that ids are provider-defined.
    var note: String? = nil
    let onPick: (String) -> Void

    @State private var query = ""

    private var results: [AgentModelDefinition] {
        ModelPickerSearch.ranked(models, query: query)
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
                                .foregroundStyle(Palette.tertiaryInk)
                                .accessibilityHidden(true)
                            Text("No models match “\(trimmedQuery)”")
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
            ModelPickerSearchField(text: $query)
        }
    }
}
#endif
