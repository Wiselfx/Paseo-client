#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Metadata → Model: the catalogue's providers and their models, one tap to
/// choose. Choosing pops back to the Metadata page.
struct MetadataModelPage: View {
    let session: HostSession

    @Environment(\.dismiss) private var dismiss

    /// The row the person just tapped, shown as chosen until the host answers. The page pops only
    /// on success, so a rejected choice stays visible with its reason.
    @State private var pendingSelection: PendingSelection?
    @State private var saveError: String?

    private struct PendingSelection: Equatable {
        let provider: String
        let modelId: String
    }

    private var catalog: AgentControlStore { session.agentControl }

    private var configuredProviders: [DaemonConfig.StructuredGenerationProvider] {
        session.hostSettings.config?.metadataGeneration?.providers ?? []
    }

    var body: some View {
        PageList {
            if let saveError {
                Section {
                    InlineBanner(.failure, title: saveError)
                        .panelRow(Palette.background)
                }
            }
            if catalog.phase == .loading, catalog.providers.isEmpty {
                Section {
                    LoadingState("Loading providers…")
                        .frame(height: 120)
                        .panelRow(Palette.background)
                }
            } else if catalog.readyProviders.isEmpty {
                Section {
                    EmptyState(
                        title: "No usable models on this host",
                        message: "Enable a provider on the Providers page first."
                    )
                    .panelRow(Palette.background)
                }
            } else {
                ForEach(providerModels, id: \.id) { entry in
                    Section {
                        ForEach(entry.models) { model in
                            modelRow(provider: entry.id, model: model)
                        }
                    } header: {
                        Text(entry.label)
                    }
                }
            }
        }
        .inlinePageTitle("Model")
        .refreshable { await catalog.refreshCatalog() }
        .task {
            if catalog.phase == .idle || catalog.catalogScopeCwd != nil {
                await catalog.loadCatalog(cwd: nil)
            }
        }
    }

    /// One section per ready provider that actually advertises models.
    private var providerModels: [(id: String, label: String, models: [AgentModelDefinition])] {
        catalog.readyProviders.compactMap { provider in
            let models = catalog.models(forProvider: provider.provider)
            guard !models.isEmpty else { return nil }
            return (id: provider.provider, label: provider.label ?? provider.provider, models: models)
        }
    }

    private func modelRow(provider: String, model: AgentModelDefinition) -> some View {
        let isSelected = isModelSelected(provider: provider, modelId: model.id)
        return ListRow(
            title: model.label,
            subtitle: model.description,
            accessory: isSelected
                ? ListRow.Accessory.checkmark(true)
                : (model.isDefault == true ? ListRow.Accessory.badge("Default") : ListRow.Accessory.none),
            action: {
                Haptics.selection()
                select(provider: provider, modelId: model.id)
            }
        )
        .panelRow()
    }

    private func isModelSelected(provider: String, modelId: String) -> Bool {
        if let pendingSelection {
            return pendingSelection.provider == provider && pendingSelection.modelId == modelId
        }
        guard let first = configuredProviders.first, first.provider == provider else { return false }
        return first.model == modelId
    }

    private func select(provider: String, modelId: String) {
        guard pendingSelection == nil else { return }
        saveError = nil
        pendingSelection = PendingSelection(provider: provider, modelId: modelId)
        let tail = Array(configuredProviders.dropFirst())
        var patch = DaemonConfigPatch()
        patch.metadataGeneration = .init(
            providers: [.init(provider: provider, model: modelId)] + tail)
        Task {
            let ok = await session.hostSettings.save(patch)
            pendingSelection = nil
            if ok {
                dismiss()
            } else {
                saveError = session.hostSettings.error ?? "The host rejected that choice."
                Haptics.failure()
            }
        }
    }
}
#endif
