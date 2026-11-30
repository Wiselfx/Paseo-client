#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Agents → Agent profiles: the host-wide named launch bundles. List, search, add,
/// edit, duplicate, reorder, move to top and delete. Persisted by writing the whole list to the
/// daemon config's `agentProfiles` key (the same mechanism the upstream client uses), and only on
/// daemons advertising `features.agentProfiles`. The composer's model picker offers these same
/// profiles (`ModelPickerProfilesSection`) and can open this roster in place.
struct AgentProfilesSection: View {
    let session: HostSession

    @State private var editing: ProfileEditTarget?
    @State private var pendingDelete: AgentProfile?
    @State private var query = ""

    var body: some View {
        Group {
            if session.hostSettings.supportsProfiles {
                sectionContent
            } else {
                SettingsSectionLabel(title: "Agent profiles")
                RowGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Not available on this host")
                            .font(.paseo(.body))
                        Text("This host runs a daemon that does not support agent profiles yet.")
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.md)
                    .frame(minHeight: 52)
                }
            }
        }
        .sheet(item: $editing) { target in
            AgentProfileEditSheet(session: session, target: target)
        }
        .confirmationDialog(
            "Delete profile?",
            item: $pendingDelete,
            titleVisibility: .visible
        ) { profile in
            Button("Delete \(profile.name)", role: .destructive) {
                remove(profile)
            }
            Button("Cancel", role: .cancel) {}
        } message: { profile in
            Text("This removes \"\(profile.name)\" from this host. Agents already created are not affected.")
        }
    }

    // MARK: List

    @ViewBuilder private var sectionContent: some View {
        SettingsSectionLabel(title: "Agent profiles")
        if !profiles.isEmpty {
            RowGroup { searchField }
        }
        RowGroup {
            if profiles.isEmpty {
                emptyState
                RowDivider()
            } else if filteredProfiles.isEmpty {
                noMatchesState
            } else {
                ForEach(filteredProfiles.enumerated(), id: \.element.id) { index, profile in
                    AgentProfileRow(
                        profile: profile,
                        catalog: session.agentControl,
                        isFirst: index == 0,
                        isLast: index == filteredProfiles.count - 1,
                        canReorder: !isSearching,
                        onEdit: { editing = ProfileEditTarget(mode: .edit, profile: profile) },
                        onDuplicate: { duplicate(profile) },
                        onMove: { move(profile: profile, offset: $0) },
                        onMoveToTop: { moveToTop(profile) },
                        onDelete: { pendingDelete = profile }
                    )
                    if index < filteredProfiles.count - 1 { RowDivider() }
                }
                RowDivider()
            }
            // Upstream's no-matches card stands alone; the add row belongs to the empty and
            // populated states only (`agent-profiles-section.tsx` roster render).
            if !(isSearching && filteredProfiles.isEmpty) {
                AddProfileRow {
                    editing = ProfileEditTarget(mode: .create, profile: nil)
                }
            }
        }
        if let error = session.hostSettings.error {
            Text(error)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.failureInk)
                .padding(.leading, Space.lg)
        }
        Text("Stored on this host, not on this device.")
            .font(.paseo(.footnote))
            .foregroundStyle(Palette.secondaryInk)
            .padding(.leading, Space.lg)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No profiles yet.")
                .font(.paseo(.body))
            Text("Bundle provider, model, mode, thinking and a note into a named profile you can start an agent from.")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 52, alignment: .leading)
    }

    private var noMatchesState: some View {
        Text("No profiles match \"\(query.trimmingCharacters(in: .whitespacesAndNewlines))\"")
            .font(.paseo(.footnote))
            .foregroundStyle(Palette.secondaryInk)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 52, alignment: .leading)
    }

    private var searchField: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.small))
                .foregroundStyle(Palette.tertiaryInk)
                .accessibilityHidden(true)
            TextField("Search profiles", text: $query)
                .font(.paseo(.body))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("settings.profiles.search")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.glyph(.regular))
                        .foregroundStyle(Palette.tertiaryInk)
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("settings.profiles.search.clear")
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 44)
    }

    private var profiles: [AgentProfile] { session.hostSettings.profiles }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var filteredProfiles: [AgentProfile] {
        guard isSearching else { return profiles }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return profiles.filter { matches($0, needle) }
    }

    private func matches(_ profile: AgentProfile, _ needle: String) -> Bool {
        var parts = [
            profile.name,
            profile.provider,
            profile.model ?? "",
            profile.notes ?? "",
            profile.systemPrompt ?? "",
        ]
        parts.append(contentsOf: AgentProfileSummary.tags(profile, catalog: session.agentControl))
        return parts.joined(separator: " ").lowercased().contains(needle)
    }

    // MARK: Mutations

    // Every mutation goes through `mutateProfiles`, which computes it against the list the
    // previous write adopted. Reading `profiles` up front and then saving would let two quick
    // taps overwrite each other, since the store only adopts the new list when the daemon replies.

    private func move(profile: AgentProfile, offset: Int) {
        Task {
            _ = await session.hostSettings.mutateProfiles { current in
                guard let index = current.firstIndex(where: { $0.id == profile.id }) else {
                    return
                }
                let target = index + offset
                guard target >= 0, target < current.count else { return }
                current.swapAt(index, target)
            }
        }
    }

    private func moveToTop(_ profile: AgentProfile) {
        Task {
            _ = await session.hostSettings.mutateProfiles { current in
                guard let index = current.firstIndex(where: { $0.id == profile.id }), index > 0
                else { return }
                let item = current.remove(at: index)
                current.insert(item, at: 0)
            }
        }
    }

    /// Inserts a copy right after its source and opens it, so the user can rename it at once.
    /// The copy gets a fresh id; everything else, including icon and options, carries over.
    private func duplicate(_ profile: AgentProfile) {
        let copyID = UUID().uuidString
        Task {
            let saved = await session.hostSettings.mutateProfiles { current in
                guard let index = current.firstIndex(where: { $0.id == profile.id }) else {
                    return
                }
                var copy = current[index]
                copy.id = copyID
                copy.name = "\(copy.name) (copy)"
                current.insert(copy, at: index + 1)
            }
            guard saved,
                let copy = session.hostSettings.profiles.first(where: { $0.id == copyID })
            else { return }
            editing = ProfileEditTarget(mode: .edit, profile: copy)
        }
    }

    private func remove(_ profile: AgentProfile) {
        Task {
            _ = await session.hostSettings.mutateProfiles { current in
                current.removeAll { $0.id == profile.id }
            }
        }
    }
}
#endif
