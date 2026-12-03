#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Providers: the host's provider catalogue. A row pushes that provider's
/// detail page; its switch stores the enable flag in the host config (UX-SPEC §5: system-blue
/// toggles). The Add provider row writes a provider from the ACP catalogue and opens its page.
struct ProvidersPage: View {
    let session: HostSession

    @State private var showAddProvider = false
    /// Set when Add provider finishes, so the new provider's page opens on top of this list.
    @State private var addedProviderID: String?

    private var catalog: AgentControlStore { session.agentControl }
    private var hostSettings: HostSettingsStore { session.hostSettings }

    var body: some View {
        PageList {
            if let actionError = catalog.actionError {
                Section {
                    InlineBanner(
                        .failure, title: actionError,
                        action: ("Try again", { Task { await catalog.refreshCatalog() } }))
                        .panelRow(Palette.background)
                }
            }
            if let saveError = hostSettings.error {
                Section {
                    InlineBanner(
                        .failure, title: saveError,
                        action: ("Try again", { Task { await hostSettings.load() } }))
                        .panelRow(Palette.background)
                }
            }
            if catalog.providers.isEmpty {
                Section {
                    stateRow
                        .panelRow(Palette.background)
                }
            } else {
                Section {
                    ForEach(catalog.providers) { provider in
                        providerRow(provider)
                    }
                } footer: {
                    Text(
                        "Enable switches are stored in the host's config; status and models come from its catalogue."
                    )
                }
            }
            if hostSettings.config == nil {
                Section {
                    InlineBanner(
                        .info,
                        title:
                            "Host config is unavailable — pull to refresh on a Host page to enable toggles."
                    )
                    .panelRow(Palette.background)
                }
            }
            Section {
                ListRow(title: "Add provider", systemImage: "plus") {
                    showAddProvider = true
                }
                .panelRow()
                .accessibilityIdentifier("settings.providers.add")
            } footer: {
                Text(
                    "Adding a provider writes it into the host's config; the host then probes it for models."
                )
            }
        }
        .inlinePageTitle("Providers")
        .refreshable { await catalog.refreshCatalog() }
        .task {
            if catalog.phase == .idle || catalog.catalogScopeCwd != nil {
                await catalog.loadCatalog(cwd: nil)
            }
        }
        .navigationDestination(item: $addedProviderID) { providerID in
            ProviderPage(session: session, providerID: providerID)
        }
        .sheet(isPresented: $showAddProvider) {
            AddProviderSheet(session: session) { providerID in
                showAddProvider = false
                addedProviderID = providerID
            }
        }
    }

    /// Loading, failure and empty states, in one full-width row.
    @ViewBuilder private var stateRow: some View {
        if catalog.phase == .loading {
            LoadingState("Loading providers…")
                .frame(height: 120)
        } else if case .failed(let message) = catalog.phase {
            InlineBanner(.failure, title: message)
                .padding(Space.lg)
        } else {
            EmptyState(
                title: "No providers reported by this host",
                message: "Providers come from the host's catalogue."
            )
            .frame(minHeight: 160)
        }
    }

    /// The row pushes the provider; the switch is a sibling so a tap on it flips the flag
    /// instead of pushing (a control inside a NavigationLink label does not get its taps).
    private func providerRow(_ provider: ProviderSnapshotEntry) -> some View {
        HStack(spacing: 0) {
            NavigationLink(value: SettingsRoute.provider(provider.provider)) {
                HStack(spacing: Space.md) {
                    StatusDot(dotKind(provider))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.label ?? provider.provider)
                            .font(.paseo(.body))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        Text(detailLine(provider))
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: Space.sm)
                    Image(systemName: "chevron.right")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.tertiaryInk)
                        .accessibilityHidden(true)
                }
                .padding(.leading, Space.lg)
                .padding(.vertical, Space.md)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.paseoRow)
            .accessibilityIdentifier("settings.providers.open.\(provider.provider)")
            if hostSettings.config != nil {
                Toggle(
                    "",
                    isOn: Binding(
                        get: { hostSettings.isProviderEnabled(provider.provider) },
                        set: { newValue in
                            save { patch in
                                patch.providers = [provider.provider: .init(enabled: newValue)]
                            }
                        })
                )
                .labelsHidden()
                .tint(Palette.toggleTint)
                .disabled(hostSettings.isSaving)
                .padding(.trailing, Space.lg)
                .accessibilityLabel("Enable \(provider.label ?? provider.provider)")
            }
        }
        .panelRow()
    }

    private func save(_ build: (inout DaemonConfigPatch) -> Void) {
        var patch = DaemonConfigPatch()
        build(&patch)
        Haptics.selection()
        Task { await hostSettings.save(patch) }
    }

    private func detailLine(_ provider: ProviderSnapshotEntry) -> String {
        let modelCount = provider.models?.count ?? 0
        let countLine = String(
            AttributedString(localized: "^[\(modelCount) model](inflect: true)", bundle: #bundle).characters)
        if hostSettings.config != nil, !hostSettings.isProviderEnabled(provider.provider) {
            return "\(countLine) · Disabled"
        }
        switch provider.status {
        case .ready: return "\(countLine) · Ready"
        case .loading: return "\(countLine) · Loading"
        case .error: return "\(countLine) · Error"
        case .unavailable: return "\(countLine) · Not available"
        case .unknown(let raw): return raw.isEmpty ? countLine : "\(countLine) · \(raw)"
        }
    }

    private func statusKind(_ status: ProviderStatus) -> StatusDot.State {
        switch status {
        case .ready: .idle
        case .loading: .running
        case .error: .failed
        case .unavailable: .idle
        case .unknown: .idle
        }
    }

    /// Hollow dot when the provider is config-disabled; otherwise its catalogue status.
    private func dotKind(_ provider: ProviderSnapshotEntry) -> StatusDot.State {
        if hostSettings.config != nil, !hostSettings.isProviderEnabled(provider.provider) {
            return .idle
        }
        return statusKind(provider.status)
    }
}
#endif
