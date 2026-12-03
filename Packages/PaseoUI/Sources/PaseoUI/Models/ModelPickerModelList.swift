#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The provider's model rows in one group, each with its profile action. Shared by the unfiltered
/// list and the search results so both draw the same rows. A `LazyVStack` builds only the rows in
/// and near the viewport: a provider catalogue can hold hundreds of models.
struct ModelPickerModelList: View {
    let models: [AgentModelDefinition]
    let selectedId: String?
    /// True only for the rows drawn under the "Older models" disclosure, so a flat all-legacy
    /// catalogue shows no "Older" tags.
    let folded: Bool
    /// Profiles grouped by `profileKey(provider:model:)`, computed once by the caller, so a row
    /// reads its own list instead of filtering the whole catalogue.
    let profilesByModel: [String: [AgentProfile]]
    let catalog: AgentControlStore?
    let onPick: (String) -> Void
    let onCreateProfile: ((AgentProfileSeed) -> Void)?
    let onEditProfile: ((AgentProfile) -> Void)?
    let onEditProfiles: (() -> Void)?

    /// The key for a profile (or a model row's lookup): a profile is offered beside a model only
    /// when both its provider and its model match.
    static func profileKey(provider: String, model: String) -> String {
        provider + "\u{1F}" + model
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(models.enumerated(), id: \.element.id) { index, model in
                // One shape per element: the last divider is hidden, not left out.
                VStack(spacing: 0) {
                    ModelPickerModelRow(
                        model: model,
                        selected: selectedId == model.id,
                        folded: folded,
                        profiled: profilesByModel[
                            Self.profileKey(provider: model.provider, model: model.id)] ?? [],
                        catalog: catalog,
                        onPick: { onPick(model.id) },
                        onCreateProfile: onCreateProfile,
                        onEditProfile: onEditProfile,
                        onEditProfiles: onEditProfiles)
                    RowDivider()
                        .opacity(index == models.count - 1 ? 0 : 1)
                }
            }
        }
        // The same panel RowGroup draws, applied to the lazy stack directly so the outer grouping
        // VStack cannot force every row to be measured.
        .background(Palette.panel, in: .rect(cornerRadius: Radius.group))
        .padding(.horizontal, Space.lg)
    }
}
#endif
