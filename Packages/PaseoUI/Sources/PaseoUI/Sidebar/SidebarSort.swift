#if canImport(UIKit)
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

    /// The "…" menu in the sidebar header: sort, row metadata and grouping; persisted in
    /// `@AppStorage("paseo.sidebar.*")`.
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
            Toggle("Show branch", isOn: $showBranch).tint(Palette.toggleTint)
            Toggle("Show diff stats", isOn: $showDiffStats).tint(Palette.toggleTint)
            Toggle("Show PR badge", isOn: $showPRBadge).tint(Palette.toggleTint)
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
            if session.labels.supportsLabels
                && (!labelCatalog.isEmpty || isLabelFilterActive)
            {
                Divider()
                Menu("Labels", systemImage: "tag") {
                    labelsFilterContent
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

    
}
#endif
