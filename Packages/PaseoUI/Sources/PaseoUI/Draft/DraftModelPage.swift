#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The model page of `DraftControlsSheet`: the chosen provider's models, the current one checked.
/// The shared list adds search, so a long catalogue can be narrowed instead of only scrolled, and
/// the saved profiles the composer can run.
struct DraftModelPage: View {
    let models: [AgentModelDefinition]
    let selectedId: String?
    /// The provider is still probing, so an empty list may yet fill in.
    let isLoading: Bool
    /// The provider's display name, so typing it filters the list as it does upstream.
    let providerLabel: String?
    /// Profiles naming a provider this draft can start, already filtered.
    var profiles: [AgentProfile] = []
    var catalog: AgentControlStore? = nil
    let onSelect: (String) -> Void
    var onApplyProfile: ((AgentProfile) -> Void)? = nil
    var onEditProfiles: (() -> Void)? = nil
    var onCreateProfileFromModel: ((AgentProfileSeed) -> Void)? = nil
    var onEditProfileFromModel: ((AgentProfile) -> Void)? = nil

    var body: some View {
        ModelPickerList(
            models: models,
            selectedId: selectedId,
            isLoading: isLoading,
            providerLabel: providerLabel,
            profiles: profiles,
            catalog: catalog,
            onPick: onSelect,
            onApplyProfile: onApplyProfile,
            onEditProfiles: onEditProfiles,
            onCreateProfileFromModel: onCreateProfileFromModel,
            onEditProfileFromModel: onEditProfileFromModel
        )
    }
}
#endif
