#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The provider's models, the current one checked, the provider default badged. The shared list
/// adds search, so a long catalogue can be narrowed instead of only scrolled, and the saved
/// profiles this agent can run.
struct AgentModelPage: View {
    let models: [AgentModelDefinition]
    let currentModelId: String?
    let isProviderLoading: Bool
    /// The provider's display name, so typing it filters the list as it does upstream.
    let providerLabel: String?
    /// Profiles naming this agent's provider, already filtered.
    var profiles: [AgentProfile] = []
    var catalog: AgentControlStore? = nil
    let onPick: (String) -> Void
    var onApplyProfile: ((AgentProfile) -> Void)? = nil
    var onEditProfiles: (() -> Void)? = nil
    var onCreateProfileFromModel: ((AgentProfileSeed) -> Void)? = nil
    var onEditProfileFromModel: ((AgentProfile) -> Void)? = nil

    var body: some View {
        ModelPickerList(
            models: models,
            selectedId: currentModelId,
            isLoading: isProviderLoading,
            providerLabel: providerLabel,
            note: "Model ids are provider-defined; the list comes from the host's catalogue.",
            profiles: profiles,
            catalog: catalog,
            onPick: onPick,
            onApplyProfile: onApplyProfile,
            onEditProfiles: onEditProfiles,
            onCreateProfileFromModel: onCreateProfileFromModel,
            onEditProfileFromModel: onEditProfileFromModel
        )
    }
}
#endif
