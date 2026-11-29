#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The provider detail sheet: status, the daemon's diagnostic log (mono, copyable), the
/// discovered models (read-only) and the config-owned custom models (add/remove).
/// Opened by tapping a provider on Settings → Providers.
struct ProviderDetailSheet: View {
    let session: HostSession
    let providerID: String

    @Environment(\.dismiss) private var dismiss

    @State private var confirmRemove = false
    @State private var removing = false
    @State private var removeError: String?

    private var entry: ProviderSnapshotEntry? { session.agentControl.provider(providerID) }
    private var diagnostic: HostSettingsStore.ProviderDiagnosticState? {
        session.hostSettings.providerDiagnostics[providerID]
    }
    private var discoveredModels: [AgentModelDefinition] {
        entry?.models ?? []
    }
    private var docsURL: URL? {
        guard let raw = entry?.docsUrl, !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    /// Config owns a derived provider and the opt-in bundled catalog providers, so only those can
    /// be removed. Plugin providers are managed through the plugin UI instead.
    /// Source: `provider-config.ts` `canRemove`.
    private var canRemove: Bool {
        guard session.hostSettings.supportsProviderRemoval,
            entry?.source == "custom",
            let settings = session.hostSettings.config?.providers[providerID]
        else { return false }
        return settings.extends != nil || Self.bundledProviderIDs.contains(providerID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                ProviderStatusSection(session: session, providerID: providerID)
                ProviderInstallationSection(session: session, providerID: providerID)
                ProviderDiagnosticSection(diagnostic: diagnostic, docsURL: docsURL)
                DiscoveredModelsSection(models: discoveredModels, emptyText: emptyDiscoveredText)
                CustomModelsSection(session: session, providerID: providerID)
                if canRemove || removing {
                    ProviderDangerZone(
                        isRemoving: removing,
                        error: removeError,
                        onRemove: { confirmRemove = true }
                    )
                }
            }
            .padding(.bottom, Space.xxl)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            await session.agentControl.refreshCatalog()
            _ = await session.hostSettings.providerDiagnostic(providerID)
            // Manual refresh bypasses the daemon's caches, including the update-check cache, and
            // clears a failed update the provider's own state has moved past.
            await session.hostSettings.refreshProviderInstallation(providerID, refresh: true)
        }
        .navigationTitle(entry?.label ?? providerID)
        .navigationBarTitleDisplayMode(.inline)
        .background(Palette.background)
        .task {
            if diagnostic == nil {
                _ = await session.hostSettings.providerDiagnostic(providerID)
            }
        }
        .task {
            if session.agentControl.phase == .idle {
                await session.agentControl.loadCatalog()
            }
        }
        .confirmationDialog(
            "Remove \(entry?.label ?? providerID)?",
            isPresented: $confirmRemove,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { removeProvider() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the provider entry from config.json. It cannot be undone.")
        }
    }

    private var emptyDiscoveredText: String {
        if session.agentControl.phase == .loading { return "Loading models…" }
        if case .failed(let message) = session.agentControl.phase { return message }
        return "No models discovered."
    }

    // MARK: Remove

    private func removeProvider() {
        guard !removing else { return }
        removing = true
        removeError = nil
        var patch = DaemonConfigPatch()
        patch.removeProviders = [providerID]
        Task {
            let saved = await session.hostSettings.save(patch)
            removing = false
            if saved {
                Haptics.success()
                dismiss()
            } else {
                removeError = session.hostSettings.error ?? "The host rejected that change."
            }
        }
    }

    /// The catalog entries that ship as opt-in bundled providers, in the upstream catalog
    /// (`acp-provider-catalog.ts` `bundledProvider`). They have no `extends`, so the config entry
    /// they create is the only sign that config owns them.
    private static let bundledProviderIDs: Set<String> = ["fx", "goose", "hermes", "hoplite"]
}
#endif
