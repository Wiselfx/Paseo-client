#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// Settings → Terminal → Terminal profiles: the host-wide saved launch commands. List, add, edit,
/// reorder and remove, persisted by writing the whole list to the daemon config's
/// `terminalProfiles` key (the same mechanism the upstream client uses).
///
/// This section shows the persisted list, not the read-time adopted one: a save writes the whole
/// list back, so resolving first would bake prompt adoption into the user's config the first time
/// they reorder a row. Upstream does the same in `TerminalProfilesSection`.
struct TerminalProfilesSection: View {
    let session: HostSession

    @State private var editing: TerminalProfileEditTarget?
    @State private var pendingDelete: TerminalProfile?

    private var profiles: [TerminalProfile] { session.hostSettings.terminalProfiles }
    private var isLoaded: Bool { session.hostSettings.config != nil }
    private var isConnected: Bool {
        if case .connected = session.connection { return true }
        return false
    }

    var body: some View {
        Section {
            if !isConnected {
                unavailableRow
            } else if !isLoaded, session.hostSettings.error == nil {
                loadingRow
            } else if isLoaded, profiles.isEmpty {
                emptyRow
            } else if isLoaded {
                ForEach(profiles) { profile in
                    TerminalProfileRow(
                        profile: profile,
                        isFirst: profile.id == profiles.first?.id,
                        isLast: profile.id == profiles.last?.id,
                        onMove: { move(profile: profile, offset: $0) },
                        onEdit: {
                            editing = TerminalProfileEditTarget(mode: .edit, profile: profile)
                        },
                        onDelete: { pendingDelete = profile }
                    )
                    .panelRow()
                }
            }
            if isConnected, isLoaded {
                ListRow(title: "Add profile", systemImage: "plus.circle") {
                    editing = TerminalProfileEditTarget(mode: .create, profile: nil)
                }
                .panelRow()
                .accessibilityIdentifier("settings.terminalProfiles.add")
            }
            if let error = session.hostSettings.error {
                Text(error)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.failureInk)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panelRow(Palette.background)
            }
        } header: {
            Text("Terminal profiles")
        } footer: {
            Text("Saved launch commands for terminals on this host. Stored on the host, not this device.")
        }
        .sheet(item: $editing) { target in
            TerminalProfileEditSheet(session: session, target: target)
        }
        .confirmationDialog(
            "Remove profile?", item: $pendingDelete, titleVisibility: .visible
        ) { profile in
            Button("Remove \(profile.name)", role: .destructive) {
                remove(profile)
            }
            Button("Cancel", role: .cancel) {}
        } message: { profile in
            Text("Remove \"\(profile.name)\"?")
        }
    }

    // MARK: Rows

    private var unavailableRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Not connected")
                .font(.paseo(.body))
            Text("Connect to this host to manage terminal profiles.")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 52, alignment: .leading)
        .panelRow()
    }

    private var loadingRow: some View {
        HStack(spacing: Space.md) {
            ProgressView().controlSize(.small)
            Text("Loading profiles…")
                .font(.paseo(.body))
                .foregroundStyle(Palette.secondaryInk)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 44)
        .panelRow()
    }

    private var emptyRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("No profiles yet.")
                .font(.paseo(.body))
            Text("Add one to launch terminals with a specific command.")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 52, alignment: .leading)
        .panelRow()
    }

    // MARK: Mutations

    private func move(profile: TerminalProfile, offset: Int) {
        var next = profiles
        guard let index = next.firstIndex(where: { $0.id == profile.id }) else { return }
        let target = index + offset
        guard target >= 0, target < next.count else { return }
        next.swapAt(index, target)
        Task { _ = await session.hostSettings.saveTerminalProfiles(next) }
    }

    private func remove(_ profile: TerminalProfile) {
        Task {
            _ = await session.hostSettings.saveTerminalProfiles(
                profiles.filter { $0.id != profile.id })
        }
    }
}
#endif
