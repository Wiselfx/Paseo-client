#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Provider detail: the config-owned custom models, with add and remove. Owns the new-model
/// field and its error, so typing here does not re-evaluate the diagnostic and discovered lists.
struct CustomModelsSection: View {
    let session: HostSession
    let providerID: String

    @State private var newModelID = ""
    @State private var modelError: String?

    private var customModels: [DaemonProviderModel] {
        session.hostSettings.additionalModels(for: providerID)
    }
    private var discoveredModels: [AgentModelDefinition] {
        session.agentControl.provider(providerID)?.models ?? []
    }

    var body: some View {
        SettingsSectionLabel(title: "Custom")
        RowGroup {
            if customModels.isEmpty {
                Text("No custom models. Add one below.")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.lg)
                    .frame(minHeight: 52)
            } else {
                ForEach(customModels.enumerated(), id: \.element.id) { index, model in
                    CustomModelRow(model: model) { removeCustomModel(model) }
                    if index < customModels.count - 1 { RowDivider() }
                }
            }
            RowDivider()
            AddCustomModelRow(modelID: $newModelID) { addCustomModel() }
        }
        // The list belongs to the host config; before it loads there is nothing to add to or
        // remove from. A save in flight must not dim the section.
        .disabled(session.hostSettings.config == nil)
        if let modelError {
            InlineBanner(.failure, title: modelError)
                .padding(.horizontal, Space.lg)
        }
        Text("Custom models live in the host's config, merged into this provider's catalogue.")
            .font(.paseo(.footnote))
            .foregroundStyle(Palette.secondaryInk)
            .padding(.leading, Space.lg)
    }

    // MARK: Add / remove custom models

    private func addCustomModel() {
        let trimmed = newModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            modelError = "Enter a model ID."
            return
        }
        if customModels.contains(where: { $0.id == trimmed })
            || discoveredModels.contains(where: { $0.id == trimmed }) {
            modelError = "A model with that ID already exists."
            return
        }
        modelError = nil
        let model = DaemonProviderModel(id: trimmed, label: trimmed)
        Task {
            // Serialized in the store, so a second quick edit composes with this one instead of
            // overwriting it. The typed id is cleared only once the host accepted the write; a
            // rejected save keeps it so the person can fix and retry.
            let ok = await session.hostSettings.mutateAdditionalModels(provider: providerID) { models in
                guard !models.contains(where: { $0.id == model.id }) else { return }
                models.append(model)
            }
            if ok {
                newModelID = ""
                await session.agentControl.refreshCatalog()
            } else {
                modelError = session.hostSettings.error ?? "The host rejected that change."
                Haptics.failure()
            }
        }
    }

    private func removeCustomModel(_ model: DaemonProviderModel) {
        modelError = nil
        Task {
            let ok = await session.hostSettings.mutateAdditionalModels(provider: providerID) { models in
                models.removeAll { $0.id == model.id }
            }
            if ok {
                await session.agentControl.refreshCatalog()
            } else {
                modelError = session.hostSettings.error ?? "The host rejected that change."
                Haptics.failure()
            }
        }
    }
}
#endif
