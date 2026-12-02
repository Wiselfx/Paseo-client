#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// The provider list behind a running service's "Tunnel ›" row.
///
/// Names only, matching upstream: a provider that cannot run says "Unavailable" and carries its
/// reason and fix underneath. Loading, empty and failed states use upstream's copy.
struct ScriptTunnelPicker: View {
    let scriptName: String
    let workspaceId: String
    let store: ScriptTunnelStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.toast) private var toast

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Tunnel")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .task { await store.loadProviders() }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var content: some View {
        let status = store.providersStatus
        if status == .idle || (status == .loading && store.providers.isEmpty) {
            VStack(spacing: Space.md) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(Palette.secondaryInk)
                Text("Checking tunnel providers...")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if status == .failed {
            VStack(spacing: Space.md) {
                Text("Failed to load tunnel providers.")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
                    .multilineTextAlignment(.center)
                if let detail = store.providersError, !detail.isEmpty {
                    Text(detail)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .multilineTextAlignment(.center)
                }
                Button("Retry") {
                    Task { await store.loadProviders(force: true) }
                }
                .font(.paseo(.callout, weight: .medium))
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.providers.isEmpty {
            Text("No tunnel providers available.")
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(store.providers) { provider in
                providerButton(provider)
            }
            .listStyle(.plain)
        }
    }

    private func providerButton(_ provider: TunnelProviderInfo) -> some View {
        let available = provider.availability.isAvailable
        let isOpening = store.isOpening(scriptName, in: workspaceId)
        return Button {
            open(provider)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.sm) {
                    Text(provider.label)
                        .font(.paseo(.callout))
                        .foregroundStyle(available ? Palette.ink : Palette.tertiaryInk)
                        .lineLimit(1)
                    Spacer(minLength: Space.sm)
                    if !available {
                        Text("Unavailable")
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                }
                if let detail = detail(for: provider) {
                    Text(detail)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!available || isOpening)
        .accessibilityLabel(provider.label)
        .accessibilityValue(available ? "Available" : "Unavailable")
        .accessibilityHint(detail(for: provider) ?? "")
    }

    private func open(_ provider: TunnelProviderInfo) {
        dismiss()
        Task {
            let opened = await store.openTunnel(
                scriptName: scriptName, providerId: provider.id, in: workspaceId)
            if !opened {
                toast?.show(
                    store.error(for: scriptName, in: workspaceId)
                        ?? "Failed to open tunnel for \(scriptName)")
            }
        }
    }

    /// What sits under a provider's name: why one cannot run and how to fix it. A provider that
    /// can run stays a single name, matching upstream's names-only list.
    private func detail(for provider: TunnelProviderInfo) -> String? {
        switch provider.availability {
        case .available:
            return nil
        case .unavailable(let reason, let installURL, let fixHint):
            var lines = [reason]
            if let fixHint { lines.append(fixHint) }
            if let installURL { lines.append(installURL) }
            return lines.joined(separator: "\n")
        case .unknown:
            return nil
        }
    }
}
#endif
