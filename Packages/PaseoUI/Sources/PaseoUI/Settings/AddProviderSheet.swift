#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The ACP provider catalogue, minus whatever this host already lists: search, then Add writes
/// the provider into the host's config, refreshes that provider and opens its detail page.
///
/// Source: `packages/app/src/provider-settings/internal/add-provider-sheet.tsx`. The catalogue is
/// client data (`ACPProviderCatalog`); the daemon has no catalog RPC.
struct AddProviderSheet: View {
    let session: HostSession
    /// Called with the provider id once it is in config and the catalogue has been refreshed.
    var onAdded: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var addingID: String?
    @State private var addError: String?
    /// Bumped when the sheet goes away. An add that finishes after the user left still writes the
    /// provider, but must not push a page the user is no longer looking at.
    @State private var openSession = 0

    private var available: [ACPProviderCatalogEntry] {
        let added = Set(session.agentControl.providers.map(\.provider))
        return ACPProviderCatalogRanking.rank(
            ACPProviderCatalog.all.filter { !added.contains($0.id) }, query: search)
    }

    var body: some View {
        SheetScaffold("Add provider", detents: .large) {
            VStack(spacing: 0) {
                searchField
                    .padding(.horizontal, Space.lg)
                    .padding(.top, Space.sm)
                    .padding(.bottom, Space.xs)
                PageList {
                    if let addError {
                        Section {
                            InlineBanner(.failure, title: addError)
                                .panelRow(Palette.background)
                        }
                    }
                    Section {
                        if available.isEmpty {
                            emptyRow
                        } else {
                            ForEach(available) { entry in
                                catalogRow(entry)
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            // Every opening starts from an empty search.
            search = ""
            addError = nil
        }
        .onDisappear { openSession += 1 }
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField(
                "Search providers", text: $search,
                prompt: Text("Search providers…").foregroundStyle(Palette.tertiaryInk)
            )
            .font(.paseo(.body))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .accessibilityIdentifier("settings.providers.add.search")
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.glyph(.regular))
                        .foregroundStyle(Palette.tertiaryInk)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.paseoPress)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Palette.chip, in: .capsule)
    }

    // MARK: Rows

    private var emptyRow: some View {
        HStack {
            Text("No providers found")
                .font(.paseo(.body))
                .foregroundStyle(Palette.secondaryInk)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .panelRow()
    }

    /// One catalogue entry: a package glyph (upstream uses provider artwork, which the app does
    /// not vendor), the name and summary, and Add.
    private func catalogRow(_ entry: ACPProviderCatalogEntry) -> some View {
        HStack(spacing: Space.md) {
            Image(systemName: "shippingbox")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                Text(entry.description)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                add(entry)
            } label: {
                if addingID == entry.id {
                    ProgressView()
                        .controlSize(.small)
                        .frame(minWidth: 32, minHeight: 22)
                } else {
                    Text("Add")
                }
            }
            .buttonStyle(.paseoSecondary)
            .disabled(addingID != nil)
            .accessibilityLabel("Add \(entry.title)")
            .accessibilityIdentifier("settings.providers.add.\(entry.id)")
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .panelRow()
    }

    // MARK: Add

    private func add(_ entry: ACPProviderCatalogEntry) {
        guard addingID == nil else { return }
        let startedIn = openSession
        addingID = entry.id
        addError = nil
        Task {
            let hostSupports: (String) -> Bool = { feature in
                session.serverInfo?.hasFeature(feature) ?? false
            }
            do {
                let patch = try ACPProviderCatalog.configPatch(
                    for: entry, hostSupports: hostSupports)
                guard await session.hostSettings.save(patch) else {
                    addError = session.hostSettings.error ?? "Couldn't add \(entry.title)."
                    addingID = nil
                    Haptics.failure()
                    return
                }
            } catch {
                addError = error.localizedDescription
                addingID = nil
                Haptics.failure()
                return
            }
            // Upstream refreshes only the provider it just added.
            await session.agentControl.refreshCatalog(providers: [entry.id])
            addingID = nil
            guard openSession == startedIn else { return }
            Haptics.success()
            onAdded(entry.id)
            dismiss()
        }
    }
}
#endif
