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
    let onSelect: (String) -> Void

    var body: some View {
        ModelPickerList(
            models: models,
            selectedId: selectedId,
            isLoading: isLoading,
            onPick: onSelect
        )
    }
}
#endif
