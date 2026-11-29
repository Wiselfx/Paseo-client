#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The model page of `DraftControlsSheet`: the chosen provider's models, the current one checked.
/// The shared list adds search, so a long catalogue can be narrowed instead of only scrolled.
struct DraftModelPage: View {
    let models: [AgentModelDefinition]
    let selectedId: String?
    /// The provider is still probing, so an empty list may yet fill in.
    let isLoading: Bool
    /// The provider's display name, so typing it filters the list as it does upstream.
    let providerLabel: String?
    let onSelect: (String) -> Void

    var body: some View {
        ModelPickerList(
            models: models,
            selectedId: selectedId,
            isLoading: isLoading,
            providerLabel: providerLabel,
            onPick: onSelect
        )
    }
}
#endif
