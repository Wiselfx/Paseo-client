#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A provider's model rows with a search field pinned below them, shared by the live agent's model
/// page and the draft's so both filter and rank the catalogue the same way.
///
/// The field sits in the thumb zone and never takes focus by itself, matching upstream's compact
/// picker, whose model search is a `SheetSearchDock` in the sheet's footer
/// (`packages/app/src/composer/agent-controls/agent-settings-drawer.tsx`,
/// `packages/app/src/components/mobile-model-page.tsx`). Filtering matches label, id, provider
/// label and description; see `ModelPickerSearch` for the ranking.
///
/// Saved profiles, when the caller supplies them, sit above the models as their own section. The
/// model rows also carry a profile action beside them (`ModelPickerModelRow`).
struct ModelPickerList: View {
    let models: [AgentModelDefinition]
    let selectedId: String?
    let isLoading: Bool
    /// The page's provider name, part of each row's search fields as upstream includes it.
    let providerLabel: String?
    /// A quiet line under the rows; the live sheet explains that ids are provider-defined.
    var note: String? = nil
    /// Profiles this composer can run, already filtered and deduped by the caller
    /// (`AgentProfilesPickerModel.applicable`).
    var profiles: [AgentProfile] = []
    /// The catalogue the profile summaries read their labels from.
    var catalog: AgentControlStore? = nil
    let onPick: (String) -> Void
    var onApplyProfile: ((AgentProfile) -> Void)? = nil
    var onEditProfiles: (() -> Void)? = nil
    var onCreateProfileFromModel: ((AgentProfileSeed) -> Void)? = nil
    var onEditProfileFromModel: ((AgentProfile) -> Void)? = nil

    @State private var query = ""
    /// The "Older models" fold. Collapsed by default; it opens when the current selection lives
    /// inside it, and stays as the user left it.
    @State private var olderExpanded = false
    /// Set when the user folds the disclosure themselves, so a catalogue refresh does not reopen
    /// it under them.
    @State private var userCollapsedOlderModels = false

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    var body: some View {
        // Rank and group once per body: the branches below read these several times, and each
        // computed call would sort/filter the whole catalogue again.
        let results = ModelPickerSearch.ranked(models, providerLabel: providerLabel, query: query)
        // Search covers the folded models too, so a query that hits an older release shows it
        // without first opening the fold.
        let partition = ModelPickerFold.partition(models)
        let matchingProfiles = ModelPickerSearch.rankedProfiles(profiles, query: query)
        let profilesByModel = Dictionary(
            grouping: profiles.filter { !($0.model ?? "").isEmpty }
        ) { ModelPickerModelList.profileKey(provider: $0.provider, model: $0.model ?? "") }
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: Space.md) {
                    if isSearching {
                        if !matchingProfiles.isEmpty {
                            ModelPickerProfilesSection(
                                profiles: matchingProfiles, catalog: catalog,
                                onApply: { onApplyProfile?($0) },
                                onEditProfiles: onEditProfiles)
                        }
                        if !results.isEmpty {
                            if !matchingProfiles.isEmpty {
                                Text("Models")
                                    .font(.paseo(.callout))
                                    .foregroundStyle(Palette.secondaryInk)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, Space.lg)
                            }
                            modelList(results, profilesByModel: profilesByModel)
                        }
                        if matchingProfiles.isEmpty && results.isEmpty {
                            noMatches
                        }
                    } else {
                        if !profiles.isEmpty {
                            ModelPickerProfilesSection(
                                profiles: profiles, catalog: catalog,
                                onApply: { onApplyProfile?($0) },
                                onEditProfiles: onEditProfiles)
                        } else if let onEditProfiles {
                            RowGroup {
                                ModelPickerCreateProfileRow(onCreate: onEditProfiles)
                            }
                            .padding(.horizontal, Space.lg)
                        }
                        if models.isEmpty {
                            emptyModels
                        } else {
                            modelList(partition.primary, profilesByModel: profilesByModel)
                            if !partition.folded.isEmpty {
                                ModelPickerFoldRow(
                                    count: partition.folded.count, expanded: $olderExpanded)
                                if olderExpanded {
                                    modelList(
                                        partition.folded, profilesByModel: profilesByModel,
                                        folded: true)
                                }
                            }
                            if let note {
                                Text(note)
                                    .font(.paseo(.footnote))
                                    .foregroundStyle(Palette.secondaryInk)
                                    .padding(.horizontal, Space.lg)
                            }
                        }
                    }
                }
            }
            // Upstream's compact model page dismisses on drag (`KEYBOARD_DISMISS_MODE`), so a
            // filtered list scrolls without leaving the keyboard up.
            .scrollDismissesKeyboard(.immediately)
            ModelPickerSearchField(text: $query)
        }
        .onAppear { expandFoldIfSelected() }
        .onChange(of: selectedId) { _, _ in expandFoldIfSelected() }
        .onChange(of: models) { _, _ in expandFoldIfSelected() }
        .onChange(of: olderExpanded) { _, expanded in
            userCollapsedOlderModels = !expanded
        }
    }

    /// Open the fold when the current model is a previous release, so the checkmark is on screen
    /// when the picker appears. Never closes a fold the user opened, and never reopens one the
    /// user closed after a catalogue refresh.
    private func expandFoldIfSelected() {
        guard !userCollapsedOlderModels,
            ModelPickerFold.selectedIsFolded(models, selectedId: selectedId)
        else { return }
        olderExpanded = true
    }

    private func modelList(
        _ rows: [AgentModelDefinition], profilesByModel: [String: [AgentProfile]],
        folded: Bool = false
    ) -> some View {
        ModelPickerModelList(
            models: rows, selectedId: selectedId, folded: folded,
            profilesByModel: profilesByModel, catalog: catalog,
            onPick: onPick, onCreateProfile: onCreateProfileFromModel,
            onEditProfile: onEditProfileFromModel, onEditProfiles: onEditProfiles)
    }

    private var emptyModels: some View {
        VStack(spacing: Space.sm) {
            if isLoading { ProgressView().controlSize(.small) }
            Text(
                isLoading
                    ? "Loading models from this provider…"
                    : "No models reported by this provider"
            )
            .font(.paseo(.callout))
            .foregroundStyle(Palette.secondaryInk)
        }
        .padding(.top, Space.xxl)
    }

    private var noMatches: some View {
        VStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.large, weight: .light))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            Text("No models match \"\(trimmedQuery)\"")
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
                .multilineTextAlignment(.center)
        }
        .padding(.top, Space.xxl)
        .padding(.horizontal, Space.lg)
    }
}
#endif
