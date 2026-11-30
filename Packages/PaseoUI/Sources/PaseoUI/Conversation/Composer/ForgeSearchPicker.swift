#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// "Attach issue or PR": a searchable forge picker for the composer, upstream's combobox in
/// sheet form (`packages/app/src/composer/index.tsx` GitHub picker, wording from
/// `en.ts` `composer.github.*`). Debounced search through `ForgeSearchStore` (modern
/// `forge.search.request` or the legacy GitHub fallback), a kind filter, and the M3j forge
/// setup callout when the host can't answer. Picking toggles the attachment into the tray.
///
/// The New-workspace sheet reuses it in `Scope.changeRequests` for its starting ref, the way
/// upstream's ref picker has a "Pull requests" list (`new-workspace/form/index.tsx`).
struct ForgeSearchPicker: View {
    /// What this picker searches. `.issuesAndChangeRequests` is the composer's attach picker;
    /// `.changeRequests` is the New-workspace starting-ref picker, which lists recent change
    /// requests before the user types and hides the kind filter.
    enum Scope: Sendable {
        case issuesAndChangeRequests
        case changeRequests
    }

    let session: HostSession
    let cwd: String
    /// GitLab wording ("Attach issue or MR", "Search issues and MRs…") when the workspace's
    /// forge is GitLab; resolved from the checkout's PR status by the presenter.
    var isMergeRequest: Bool = false
    /// Called with the picked item; the presenter toggles it into the tray and dismisses.
    var onPick: (ForgeSearchItem) -> Void
    /// Items already in the tray, for the checkmark (upstream's selected state).
    var selectedIds: [String] = []
    /// What to search; see `Scope`.
    var scope: Scope = .issuesAndChangeRequests
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var kindFilter: KindFilter = .all
    @State private var result: ForgeSearchResult?
    @State private var isSearching = false
    @State private var searchError: String?

    private var store: ForgeSearchStore { session.forgeSearch }

    enum KindFilter: String, CaseIterable {
        case all
        case issues
        case changeRequests

        var kinds: [ForgeSearchItem.Kind]? {
            switch self {
            case .all: nil
            case .issues: [.issue]
            case .changeRequests: [.changeRequest]
            }
        }
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Change requests only: the New-workspace sheet's "Start from" picker.
    private var isChangeRequestPicker: Bool { scope == .changeRequests }
    private var changeRequestName: String { isMergeRequest ? "merge request" : "pull request" }

    private var title: String {
        if isChangeRequestPicker { return "Choose a \(changeRequestName)" }
        return isMergeRequest ? "Attach issue or MR" : "Attach issue or PR"
    }
    private var placeholder: String {
        if isChangeRequestPicker { return "Search \(changeRequestName)s…" }
        return isMergeRequest ? "Search issues and MRs…" : "Search issues and PRs…"
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: title) { dismiss() }
            VStack(alignment: .leading, spacing: 12) {
                searchField
                if !isChangeRequestPicker { kindFilterRow }
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        // Debounced like the Add project search (300 ms); the store picks the transport. The task
        // is cancelled by SwiftUI when the key changes or the sheet goes away.
        .task(id: ForgeSearchKey(query: query, kind: kindFilter)) { await search() }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
            // The title is the field's VoiceOver name; the prompt is only drawn while it is empty.
            TextField(placeholder, text: $query, prompt: Text(placeholder).foregroundStyle(Palette.secondaryInk))
                .font(.paseo(.body))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if isSearching {
                ProgressView().controlSize(.small)
            } else if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .font(.glyph(.regular))
                    .foregroundStyle(Palette.tertiaryInk)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        // A minimum, not a fixed height: the field's body text grows with Dynamic Type.
        .frame(minHeight: 44)
        .background(Palette.chip, in: .capsule)
    }

    private var kindFilterRow: some View {
        HStack(spacing: 6) {
            ForEach(KindFilter.allCases, id: \.self) { filter in
                Button {
                    kindFilter = filter
                } label: {
                    Text(filterLabel(filter))
                        .font(.paseo(.footnote, weight: kindFilter == filter ? .medium : .regular))
                        .foregroundStyle(
                            kindFilter == filter ? Palette.background : Palette.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(
                            kindFilter == filter ? Palette.ink : Palette.chip,
                            in: .capsule)
                        .padding(.vertical, 4)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(kindFilter == filter ? .isSelected : [])
            }
        }
        .paseoFeedback(.selection, trigger: kindFilter)
    }

    private func filterLabel(_ filter: KindFilter) -> String {
        switch filter {
        case .all: "All"
        case .issues: "Issues"
        case .changeRequests: isMergeRequest ? "MRs" : "PRs"
        }
    }

    @ViewBuilder private var content: some View {
        if let forgeCallout {
            authCallout(forgeCallout)
        }
        if let searchError {
            Text(searchError)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.failureInk)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let result, let error = result.error, !error.isEmpty {
            Text(error)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.failureInk)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let result {
            let items = visibleItems
            if items.isEmpty {
                if !isSearching {
                    if trimmedQuery.isEmpty {
                        if isChangeRequestPicker {
                            ContentUnavailableView(
                                isMergeRequest ? "No merge requests" : "No pull requests",
                                systemImage: "arrow.triangle.branch")
                        } else {
                            ContentUnavailableView(
                                isMergeRequest ? "Search issues and MRs" : "Search issues and PRs",
                                systemImage: "magnifyingglass")
                        }
                    } else {
                        ContentUnavailableView.search(text: trimmedQuery)
                    }
                }
            } else {
                ScrollView {
                    RowGroup {
                        ForEach(items.enumerated(), id: \.element.id) { index, item in
                            resultRow(item)
                            if index < items.count - 1 { RowDivider() }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    /// The rows to draw. The New-workspace picker lists only change requests with a head ref:
    /// a workspace checks that ref out, so a row without one has nothing to start from
    /// (upstream's `buildPickerOptionData` skips `!pr.headRefName`).
    private var visibleItems: [ForgeSearchItem] {
        guard let result else { return [] }
        guard isChangeRequestPicker else { return result.items }
        return result.items.filter {
            !($0.headRefName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
    }

    /// The M3j forge setup callout, reused: same titles and host commands as the Changes page.
    private enum AuthCallout: Equatable {
        case cliMissing
        case unauthenticated

        var title: String {
            switch self {
            case .cliMissing: "GitHub CLI isn't installed on this host"
            case .unauthenticated: "GitHub CLI isn't authenticated on this host"
            }
        }

        var commands: [String] {
            switch self {
            case .cliMissing: ["brew install gh", "sudo apt install gh", "gh auth login"]
            case .unauthenticated: ["gh auth login"]
            }
        }
    }

    private var forgeCallout: AuthCallout? {
        switch result?.authState {
        case .cliMissing: .cliMissing
        case .unauthenticated: .unauthenticated
        default: nil
        }
    }

    private func authCallout(_ callout: AuthCallout) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(callout.title)
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.ink)
            Text("Run this on the host, then refresh:")
                .font(.paseo(.caption))
                .foregroundStyle(Palette.secondaryInk)
            ForEach(callout.commands, id: \.self) { command in
                Text(command)
                    .font(.paseo(.codeSmall))
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Palette.chip, in: .rect(cornerRadius: Radius.sm))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.warning.opacity(0.08), in: .rect(cornerRadius: Radius.md))
    }

    private func resultRow(_ item: ForgeSearchItem) -> some View {
        let selected = selectedIds.contains(item.id)
        return Button {
            onPick(item)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.kind == .changeRequest ? "arrow.triangle.branch" : "exclamationmark.circle")
                    .font(.glyph(.regular))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.resultTitle(item))
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if !item.labels.isEmpty {
                        Text(item.labels.joined(separator: " · "))
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.tertiaryInk)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .accessibilityLabel("Selected")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), select")
        .accessibilityValue(selected ? "Selected" : "")
    }

    private static func resultTitle(_ item: ForgeSearchItem) -> String {
        guard let number = item.number else { return item.title }
        return "#\(number) \(item.title)"
    }

    /// The search for the current `query` and filter, run by `task(id:)`. A cancelled run leaves
    /// `isSearching` to its successor. The attach picker searches only once there is a query;
    /// the New-workspace picker searches an empty query too, listing recent change requests
    /// (upstream's ref picker sends `query: ""` when nothing is typed). The empty-query return
    /// always clears `isSearching`, so backspacing mid-search cannot leave the spinner up.
    private func search() async {
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let trimmed = trimmedQuery
        if trimmed.isEmpty, !isChangeRequestPicker {
            isSearching = false
            result = nil
            searchError = nil
            return
        }
        isSearching = true
        let kinds: [ForgeSearchItem.Kind]? =
            isChangeRequestPicker ? [.changeRequest] : kindFilter.kinds
        let found = await store.search(cwd: cwd, query: trimmed, kinds: kinds)
        guard !Task.isCancelled else { return }
        isSearching = false
        result = found
        searchError = store.error
    }
}
#endif
