#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// Row sort: manual drag order, last prompt, last activity (default), creation date or name.
/// Persisted per device.
enum SidebarSort: String, CaseIterable, Identifiable {
    case manual, lastPrompt, activity, created, name

    var id: String { rawValue }
    var title: String {
        switch self {
        case .manual: "Manual"
        case .lastPrompt: "Last prompt"
        case .activity: "Last activity"
        case .created: "Created"
        case .name: "Name"
        }
    }
}
extension PaseoSidebar {
    /// The rows inside the "Labels" submenu of the display options: every known label, then
    /// "Unlabelled", a way to clear the filter, and the manage sheet.
    ///
    /// Selecting several labels includes workspaces carrying any of them, as upstream
    /// `filterWorkspacesByLabels` does; pressing a selected row again removes it.
    @ViewBuilder var labelsFilterContent: some View {
        ForEach(labelCatalog, id: \.name) { label in
            Button {
                Haptics.selection()
                toggleLabelFilter(label.name)
            } label: {
                HStack(spacing: 8) {
                    WorkspaceLabelDot(color: label.color)
                    Text(label.name)
                    Spacer(minLength: 12)
                    if isLabelFilterSelected(label.name) {
                        Image(systemName: "checkmark")
                    }
                }
            }
            .accessibilityAddTraits(isLabelFilterSelected(label.name) ? .isSelected : [])
        }
        Button {
            Haptics.selection()
            toggleUnlabelledFilter()
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .strokeBorder(Palette.captionInk, lineWidth: 1)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text("Unlabelled")
                Spacer(minLength: 12)
                if isUnlabelledFilterSelected {
                    Image(systemName: "checkmark")
                }
            }
        }
        .accessibilityAddTraits(isUnlabelledFilterSelected ? .isSelected : [])
        if isLabelFilterActive {
            Divider()
            Button("Clear filter") {
                Haptics.selection()
                clearLabelFilter()
            }
        }
        Divider()
        Button("Manage labels…", systemImage: "slider.horizontal.3") {
            sheet = .labelsManager
        }
    }

    /// The "Project" submenu of the display options: "All projects" and one row per known
    /// project. Upstream's project filter is an allowlist over project view keys; a workspace
    /// belongs to exactly one project, so selection is a plain membership test. The stored keys
    /// are resolved against the projects that still exist, so a removed project cannot pin the
    /// sidebar to nothing — `resolveProjectFilterIds` is the only definition of "active".
    @ViewBuilder var projectFilterContent: some View {
        let selected = projectFilterIds
        Button {
            Haptics.selection()
            clearProjectFilter()
        } label: {
            HStack(spacing: 8) {
                Text("All projects")
                Spacer(minLength: 12)
                if selected.isEmpty {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityLabel("All projects")
        .accessibilityAddTraits(selected.isEmpty ? .isSelected : [])
        ForEach(session.workspaceDirectory.projects) { project in
            Button {
                Haptics.selection()
                toggleProjectFilter(project.projectId)
            } label: {
                HStack(spacing: 8) {
                    Text(projectTitle(project))
                    Spacer(minLength: 12)
                    if selected.contains(project.projectId) {
                        Image(systemName: "checkmark")
                            .accessibilityHidden(true)
                    }
                }
            }
            .accessibilityLabel(projectTitle(project))
            .accessibilityAddTraits(
                selected.contains(project.projectId) ? .isSelected : [])
        }
        if !selected.isEmpty {
            Divider()
            Button("Clear filter") {
                Haptics.selection()
                clearProjectFilter()
            }
        }
    }

    /// The "…" menu in the sidebar header: sort, row metadata, grouping, project filter and
    /// labels; persisted in `@AppStorage("paseo.sidebar.*")`.
    var displayOptionsMenu: some View {
        Menu {
            // Status groups run in a fixed urgency order, so the row sort and "active first"
            // have nothing to arrange there (upstream hides its sort page outside project mode).
            if sidebarGrouping != .status {
                Picker(
                    "Sort",
                    selection: $sidebarSort
                ) {
                    ForEach(SidebarSort.allCases) { sort in
                        Text(sort.title).tag(sort)
                    }
                }
                Divider()
            }
            Picker(
                "Title",
                selection: $sidebarTitleSource
            ) {
                ForEach(SidebarTitleSource.allCases) { source in
                    Text(source.label).tag(source)
                }
            }
            Divider()
            Toggle("Show branch", isOn: $showBranch).tint(Palette.toggleTint)
            Toggle("Show diff stats", isOn: $showDiffStats).tint(Palette.toggleTint)
            Toggle("Show PR badge", isOn: $showPRBadge).tint(Palette.toggleTint)
            Picker(
                "Checks",
                selection: $sidebarChecksDisplay
            ) {
                ForEach(SidebarChecksDisplay.allCases) { display in
                    Text(display.label).tag(display)
                }
            }
            Toggle("Show services", isOn: $showServices).tint(Palette.toggleTint)
            Picker(
                "Group by",
                selection: $sidebarGrouping
            ) {
                ForEach(SidebarGrouping.allCases) { grouping in
                    Text(grouping.title).tag(grouping)
                }
            }
            // Manual order is the user's arrangement; floating running rows would override it.
            if sidebarGrouping != .status && sidebarSort != .manual {
                Toggle("Active first", isOn: $activeFirst).tint(Palette.toggleTint)
            }
            if showsProjectFilter || showsLabelFilter {
                Divider()
                if showsProjectFilter {
                    Menu("Project", systemImage: "folder") {
                        projectFilterContent
                    }
                }
                if showsLabelFilter {
                    Menu("Labels", systemImage: "tag") {
                        labelsFilterContent
                    }
                }
            }
        } label: {
            Label("Sidebar options", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .font(.glyph(.large, weight: .light))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: 44, height: 44)
        }
    }

    // MARK: Project filter

    // No host filter: the app holds one `HostSession` at a time, and upstream hides its Host
    // page when fewer than two hosts are visible (`showHostFilter = hosts.length > 1`). It
    // becomes meaningful with multi-host aggregation (SA47).
    /// Upstream hides its project page when one project is the whole sidebar: filtering to it
    /// would be a no-op with a menu row attached.
    var showsProjectFilter: Bool {
        session.workspaceDirectory.projects.count > 1
    }

    /// The resolved selection: stored project ids intersected with the projects the sidebar can
    /// see. Empty means "All projects" — both when nothing is selected and when every selected
    /// project has gone away. Resolving at read time (rather than deleting stored keys) is what
    /// upstream `resolveActiveProjectFilters` does; the project list is empty while the host is
    /// away, so absence at one moment does not mean the filter should be forgotten.
    var projectFilterIds: Set<String> {
        Self.resolveProjectFilterIds(
            projectFilter,
            available: Set(session.workspaceDirectory.projects.map(\.projectId)))
    }

    func isProjectFilterSelected(_ projectId: String) -> Bool {
        projectFilterIds.contains(projectId)
    }

    func toggleProjectFilter(_ projectId: String) {
        var ids = projectFilterIds
        if ids.contains(projectId) {
            ids.remove(projectId)
        } else {
            ids.insert(projectId)
        }
        projectFilter = Self.encodeProjectFilterIds(ids)
    }

    func clearProjectFilter() {
        projectFilter = ""
    }

    /// A workspace belongs to exactly one project, so this is a plain allowlist, as upstream
    /// `filterWorkspacesByProjects`. Empty keys mean every project.
    func matchesProjectFilter(_ workspace: WorkspaceDescriptor, keys: Set<String>) -> Bool {
        keys.isEmpty || keys.contains(workspace.projectId)
    }

    /// Multi-select writes a JSON array of project ids. A single raw id stored by an earlier
    /// build still parses as that one id.
    nonisolated static func decodeProjectFilterIds(_ raw: String) -> Set<String> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.hasPrefix("["),
            let ids = try? JSONDecoder().decode([String].self, from: Data(trimmed.utf8))
        {
            return Set(ids.filter { !$0.isEmpty })
        }
        return [trimmed]
    }

    nonisolated static func resolveProjectFilterIds(
        _ raw: String, available: Set<String>
    ) -> Set<String> {
        decodeProjectFilterIds(raw).intersection(available)
    }

    nonisolated static func encodeProjectFilterIds(_ ids: Set<String>) -> String {
        guard !ids.isEmpty, let data = try? JSONEncoder().encode(ids.sorted()) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Labels visibility

    var showsLabelFilter: Bool {
        session.labels.supportsLabels && (!labelCatalog.isEmpty || isLabelFilterActive)
    }
}
#endif
