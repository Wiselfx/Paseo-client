#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The provider's model rows in one group, each with its profile action. Shared by the unfiltered
/// list and the search results so both draw the same rows.
struct ModelPickerModelList: View {
    let models: [AgentModelDefinition]
    let selectedId: String?
    let profiles: [AgentProfile]
    let catalog: AgentControlStore?
    let onPick: (String) -> Void
    let onCreateProfile: ((AgentProfileSeed) -> Void)?
    let onEditProfile: ((AgentProfile) -> Void)?
    let onEditProfiles: (() -> Void)?

    var body: some View {
        RowGroup {
            ForEach(models.enumerated(), id: \.element.id) { index, model in
                ModelPickerModelRow(
                    model: model,
                    selected: selectedId == model.id,
                    profiled: profiles.filter {
                        $0.provider == model.provider && ($0.model ?? "") == model.id
                    },
                    catalog: catalog,
                    onPick: { onPick(model.id) },
                    onCreateProfile: onCreateProfile,
                    onEditProfile: onEditProfile,
                    onEditProfiles: onEditProfiles)
                if index < models.count - 1 { RowDivider() }
            }
        }
        .padding(.horizontal, Space.lg)
    }
}
#endif
