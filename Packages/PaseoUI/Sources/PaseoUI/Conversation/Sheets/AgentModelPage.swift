#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The provider's models, the current one checked, the provider default badged. The shared list
/// adds search, so a long catalogue can be narrowed instead of only scrolled.
struct AgentModelPage: View {
    let models: [AgentModelDefinition]
    let currentModelId: String?
    let isProviderLoading: Bool
    let onPick: (String) -> Void

    var body: some View {
        ModelPickerList(
            models: models,
            selectedId: currentModelId,
            isLoading: isProviderLoading,
            note: "Model ids are provider-defined; the list comes from the host's catalogue.",
            onPick: onPick
        )
    }
}
#endif
