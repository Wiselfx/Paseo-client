#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI
import UIKit

/// Add a project three ways: open an existing folder (typed path or a host folder browser),
/// create a new folder under a chosen parent, or clone from GitHub (repository search, a pasted
/// Git URL, or `owner/repo` over HTTPS or SSH). Clone creates a `.local` workspace for the fresh
/// project before dismissing.
///
/// "Stars" are not on the wire (`GithubRepository` carries id/name/owner/description/visibility/
/// updatedAt), so rows show owner/name, description, a Private chip when applicable, and the
/// last-update age.
struct AddProjectSheet: View {
    let session: HostSession
    /// Called with a toast line once the project (and, for clones, its workspace) is ready.
    var onDone: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .folder
    @State private var path = ""
    @State private var search = ""
    @State private var results: [GithubRepository] = []
    @State private var searchState: SearchState = .idle
    @State private var selected: CloneChoice?
    @State private var cloneLocation = ""
    @State private var searchTask: Task<Void, Never>?
    @State private var folderName = ""
    @State private var location = ""
    /// The one folder browser the sheet can push; each tab opens it for its own path.
    @State private var browserDestination: BrowserDestination?

    enum Mode: String, CaseIterable, Identifiable {
        case folder
        case github
        case newFolder
        var id: String { rawValue }
        var title: String {
            switch self {
            case .folder: return "Existing"
            case .github: return "Clone"
            case .newFolder: return "New folder"
            }
        }
    }

    enum SearchState: Equatable {
        case idle
        case searching
        case empty
        case failed(String)
    }

    /// The folder browser the sheet pushes, and which tab's path its choice fills.
    private enum BrowserDestination: Hashable {
        case existingFolder
        case newFolderLocation
        case cloneLocation
    }

    private var directory: WorkspaceDirectory { session.workspaceDirectory }
    private var canClone: Bool { directory.supportsGithubClone }
    private var canSearch: Bool { directory.supportsGithubRepositorySearch }

    var body: some View {
        SheetScaffold("Add project", detents: .large, confirm: confirmAction) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    modePicker
                    switch mode {
                    case .folder: folderMode
                    case .github: githubMode
                    case .newFolder: newFolderMode
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.bottom, Space.lg)
            }
            .scrollIndicators(.hidden)
            .navigationDestination(item: $browserDestination) { destination in
                switch destination {
                case .existingFolder:
                    AddProjectFolderBrowser(
                        directory: directory, startPath: browseStartPath, title: "Choose folder"
                    ) { path = $0 }
                case .newFolderLocation:
                    AddProjectFolderBrowser(
                        directory: directory, startPath: locationStartPath,
                        title: "Choose location"
                    ) { location = $0 }
                case .cloneLocation:
                    AddProjectFolderBrowser(
                        directory: directory, startPath: cloneLocationStartPath,
                        title: "Choose location"
                    ) { cloneLocation = $0 }
                }
            }
        }
    }

    /// The bar's one button: open a folder, create one, or clone the picked repository.
    private var confirmAction: SheetConfirm? {
        switch mode {
        case .folder:
            return SheetConfirm(
                "Add project", isEnabled: canAdd, isWorking: directory.isAddingProject,
                identifier: "addProject.confirm"
            ) {
                Task { await addFromPath() }
            }
        case .newFolder:
            return SheetConfirm(
                "Create", isEnabled: canCreateFolder,
                isWorking: directory.isCreatingProjectDirectory,
                identifier: "addProject.create"
            ) {
                Task { await createFolder() }
            }
        case .github:
            guard let selected else { return nil }
            return SheetConfirm(
                "Clone", isEnabled: canCloneRepository(selected), isWorking: directory.isCloning,
                identifier: "addProject.clone"
            ) {
                Task { await clone(selected) }
            }
        }
    }

    // MARK: Mode picker

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(availableModes) { choice in
                Button {
                    mode = choice
                } label: {
                    Text(choice.title)
                        .font(.paseo(.callout, weight: mode == choice ? .medium : .regular))
                        .foregroundStyle(
                            mode == choice ? Palette.background : Palette.ink)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 32)
                        .background(
                            mode == choice ? Palette.ink : Color.clear, in: .capsule)
                        // The capsule stays 32 pt; the tap target around it is 44.
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.paseoPress)
                .accessibilityAddTraits(mode == choice ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Palette.chip, in: .capsule)
        .padding(.top, 4)
        .paseoFeedback(.selection, trigger: mode)
    }

    private var availableModes: [Mode] {
        canClone ? Mode.allCases : [.folder, .newFolder]
    }

    // MARK: Folder mode

    private var folderMode: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowGroup {
                HStack(spacing: 12) {
                    // The field carries the name VoiceOver reads; the visible label would repeat it.
                    Text("Path")
                        .font(.paseo(.body))
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    TextField(
                        "Path", text: $path,
                        prompt: Text("~/dev/my-app").foregroundStyle(Palette.secondaryInk)
                    )
                    .font(.paseo(.code))
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit {
                        if canAdd { Task { await addFromPath() } }
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                RowDivider()
                ListRow(
                    title: "Browse folders", systemImage: "folder", accessory: .chevron
                ) {
                    browserDestination = .existingFolder
                }
                .disabled(directory.isAddingProject)
            }
            Text("The host registers an existing folder as a project. Nothing is created on disk.")
                .font(.paseo(.caption))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
            if let actionError = directory.actionError {
                InlineBanner(.failure, title: actionError)
            }
        }
    }

    /// Where the browser opens: the typed path's parent when it is an address, else the default.
    private var browseStartPath: String {
        let typed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isOpenableProjectPath(typed) else { return defaultLocation }
        return parentDirectory(of: typed) ?? typed
    }

    /// A folder known to exist on the host: a recent project's parent, else the host's home.
    private var defaultLocation: String {
        for project in directory.projects {
            let root = project.projectRootPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parent = parentDirectory(of: root) { return parent }
        }
        return "~"
    }


    // MARK: New folder mode

    private var newFolderMode: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowGroup {
                HStack(spacing: 12) {
                    Text("Name")
                        .font(.paseo(.body))
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    TextField(
                        "Name", text: $folderName,
                        prompt: Text("my-project").foregroundStyle(Palette.secondaryInk)
                    )
                    .font(.paseo(.body))
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit {
                        if canCreateFolder { Task { await createFolder() } }
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                RowDivider()
                Button {
                    browserDestination = .newFolderLocation
                } label: {
                    HStack(spacing: 12) {
                        Text("Location")
                            .font(.paseo(.body))
                        Spacer(minLength: 8)
                        Text(effectiveLocation)
                            .font(.paseo(.code))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "chevron.right")
                            .font(.glyph(.small, weight: .semibold))
                            .foregroundStyle(Palette.tertiaryInk)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .contentShape(.rect)
                }
                .buttonStyle(.paseoRow)
                .accessibilityLabel("Location, \(effectiveLocation)")
                .disabled(!directory.supportsCreateDirectory || directory.isCreatingProjectDirectory)
            }
            if directory.supportsCreateDirectory {
                Text("Creates “\(newFolderDestination)” on the host and registers it as a project.")
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.leading, 4)
            } else {
                InlineBanner(.info, title: "Update the host to create folders.")
            }
            if let newFolderNameError {
                Text(newFolderNameError)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.failureInk)
                    .padding(.leading, 4)
            }
            if let actionError = directory.actionError {
                InlineBanner(.failure, title: actionError)
            }
        }
    }

    private var effectiveLocation: String {
        let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultLocation : trimmed
    }

    private var locationStartPath: String {
        let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        return isOpenableProjectPath(trimmed) ? trimmed : defaultLocation
    }

    /// Why the typed name cannot be a folder; nil while empty or valid.
    private var newFolderNameError: String? {
        guard !folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return validateNewFolderName(folderName)
    }

    private var newFolderDestination: String {
        guard newFolderNameError == nil else { return effectiveLocation }
        let name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return effectiveLocation }
        return joinDirectoryPath(effectiveLocation, name)
    }

    private var canCreateFolder: Bool {
        directory.supportsCreateDirectory
            && !directory.isCreatingProjectDirectory
            && !folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && newFolderNameError == nil
    }

    private func createFolder() async {
        guard canCreateFolder else { return }
        let name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let project = await directory.createProjectDirectory(
                parentPath: effectiveLocation, name: name)
        else {
            Haptics.failure()
            return
        }
        Haptics.success()
        onDone("Created \(project.projectCustomName ?? project.projectDisplayName)")
        dismiss()
    }

    private var canAdd: Bool {
        !directory.isAddingProject
            && !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func addFromPath() async {
        let target = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        guard let project = await directory.addProject(cwd: target) else {
            Haptics.failure()
            return
        }
        Haptics.success()
        onDone("Added \(project.projectCustomName ?? project.projectDisplayName)")
        dismiss()
    }

    // MARK: GitHub mode

    private var githubMode: some View {
        VStack(alignment: .leading, spacing: 12) {
            searchField
            if !canSearch {
                Text("Search is unavailable on this host. Paste a Git URL or owner/repo.")
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.leading, 4)
            }
            if selected == nil {
                resultsSection
            } else {
                destinationSection
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
            TextField(
                "Search GitHub or enter a repository", text: $search,
                prompt: Text(searchPrompt).foregroundStyle(Palette.tertiaryInk)
            )
            .font(.paseo(.body))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onChange(of: search) { _, query in
                // A new query invalidates the picked repository (upstream `setAddProjectQuery`).
                selected = nil
                if canSearch { scheduleSearch(query) }
            }
            if searchState == .searching {
                InlineProgress()
            } else if !search.isEmpty {
                Button {
                    searchTask?.cancel()
                    search = ""
                    searchState = .idle
                    results = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.glyph(.regular))
                        .foregroundStyle(Palette.tertiaryInk)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.paseoPress)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Palette.chip, in: .capsule)
        .padding(.top, 2)
    }

    private var searchPrompt: String {
        canSearch ? "Search GitHub or paste a Git URL" : "Paste a Git URL or owner/repo"
    }

    @ViewBuilder private var resultsSection: some View {
        let choices = cloneChoices
        if choices.isEmpty {
            switch searchState {
            case .idle:
                Text(canSearch ? "Search GitHub or paste a Git URL." : "Paste a Git URL or owner/repo.")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
            case .searching:
                EmptyView()
            case .empty:
                Text("No repositories match “\(search)”.")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
            case .failed(let message):
                InlineBanner(.failure, title: message)
                    .padding(.top, Space.lg)
            }
        } else {
            if case .failed(let message) = searchState {
                InlineBanner(.failure, title: message)
            }
            RowGroup {
                ForEach(choices) { choice in
                    cloneRow(choice)
                    if choice.id != choices.last?.id { RowDivider() }
                }
            }
        }
    }

    private func cloneRow(_ choice: CloneChoice) -> some View {
        Button {
            selected = choice
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(choice.title)
                        .font(.paseo(.callout, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if choice.visibility == .private {
                        Text("Private")
                            .font(.paseo(.caption2, weight: .semibold))
                            .foregroundStyle(Palette.secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Palette.chip, in: .capsule)
                    }
                    Spacer(minLength: 4)
                    if let updatedAt = choice.updatedAt {
                        Text(WorkspaceFileFormat.relativeModified(updatedAt))
                            .font(.paseo(.caption2))
                            .foregroundStyle(Palette.tertiaryInk)
                    }
                }
                if let description = choice.description, !description.isEmpty {
                    Text(description)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.paseoRow)
        .accessibilityLabel(choice.accessibilityLabel)
        .paseoFeedback(.selection, trigger: selected == choice) { _, new in new }
    }

    private var destinationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    selected = nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.glyph(.small, weight: .semibold))
                        Text("All repositories")
                            .font(.paseo(.footnote, weight: .medium))
                    }
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.vertical, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(.paseoPress)
                .accessibilityLabel("All repositories, back to search results")
            }
            if let selected {
                HStack(spacing: 6) {
                    Image(systemName: "shippingbox")
                        .font(.glyph(.regular))
                        .foregroundStyle(Palette.secondaryInk)
                    Text(selected.title)
                        .font(.paseo(.callout, weight: .medium))
                        .lineLimit(1)
                }
            }
            RowGroup {
                Button {
                    browserDestination = .cloneLocation
                } label: {
                    HStack(spacing: 12) {
                        Text("Location")
                            .font(.paseo(.callout))
                        Spacer(minLength: 8)
                        Text(effectiveCloneLocation)
                            .font(.paseo(.code))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "chevron.right")
                            .font(.glyph(.small, weight: .semibold))
                            .foregroundStyle(Palette.tertiaryInk)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .contentShape(.rect)
                }
                .buttonStyle(.paseoRow)
                .accessibilityLabel("Clone location, \(effectiveCloneLocation)")
                .disabled(directory.isCloning)
            }
            Text("Clones into “\(cloneDestination)”.")
                .font(.paseo(.caption))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
            if let actionError = directory.actionError {
                InlineBanner(.failure, title: actionError)
            }
        }
    }

    private var effectiveCloneLocation: String {
        let trimmed = cloneLocation.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultLocation : trimmed
    }

    private var cloneLocationStartPath: String {
        let trimmed = cloneLocation.trimmingCharacters(in: .whitespacesAndNewlines)
        return isOpenableProjectPath(trimmed) ? trimmed : defaultLocation
    }

    private var cloneDestination: String {
        guard let selected else { return effectiveCloneLocation }
        let name = checkoutName(for: selected.nameWithOwner)
        guard !name.isEmpty else { return effectiveCloneLocation }
        return joinDirectoryPath(effectiveCloneLocation, name)
    }


    private func canCloneRepository(_ choice: CloneChoice) -> Bool {
        !directory.isCloning
            && !effectiveCloneLocation.isEmpty
            && !choice.cloneURL.isEmpty
    }

    private func clone(_ choice: CloneChoice) async {
        let target = effectiveCloneLocation
        guard !target.isEmpty else { return }
        // The daemon treats the target as the parent folder and appends the repository's name.
        guard
            let project = await directory.cloneGithubProject(
                repo: choice.cloneURL, into: target,
                protocol: choice.cloneProtocol ?? .https)
        else {
            Haptics.failure()
            return
        }
        // The clone produced a project but no workspace; register the local checkout so there is
        // somewhere to land. Failure to do so is not fatal — the project itself was added.
        let created = await directory.createWorkspace(in: project, source: .local)
        let name = project.projectCustomName ?? project.projectDisplayName
        Haptics.success()
        onDone(created == nil ? "Cloned \(name)" : "Cloned \(name) — workspace ready")
        dismiss()
    }

    private func scheduleSearch(_ query: String) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            searchState = .idle
            return
        }
        // A pasted remote is cloned as typed; GitHub search cannot answer it.
        if isCompleteGitRemote(trimmed) {
            results = []
            searchState = .idle
            return
        }
        searchState = .searching
        searchTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            let found = await directory.searchGithubRepositories(trimmed, limit: 15)
            guard !Task.isCancelled else { return }
            results = found
            if found.isEmpty {
                if let error = directory.actionError {
                    searchState = .failed(error)
                } else {
                    searchState = .empty
                }
            } else {
                searchState = .idle
            }
        }
    }

    /// The rows the Clone tab offers, mirroring upstream `buildCloneChoices`: an exact search hit
    /// for the query comes first and suppresses the typed rows; otherwise the typed rows come
    /// first and the search results follow.
    private var cloneChoices: [CloneChoice] {
        let normalized = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let found = results.map(CloneChoice.init(repository:))
        let exact = found.filter {
            $0.nameWithOwner.lowercased() == normalized
                || $0.cloneURL.lowercased() == normalized
        }
        guard exact.isEmpty else { return exact + found.filter { !exact.contains($0) } }
        return manualCloneChoices(search) + found
    }

    /// A pasted Git URL, or `owner/repo` once per protocol. Mirrors upstream
    /// `buildManualGithubRepositoryChoices`.
    private func manualCloneChoices(_ query: String) -> [CloneChoice] {
        let repo = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !repo.isEmpty else { return [] }
        if isCompleteGitRemote(repo) {
            return [
                CloneChoice(
                    id: "manual:\(repo)", nameWithOwner: remoteDisplayName(repo),
                    cloneURL: repo, cloneProtocol: nil,
                    description: "Clone this repository URL", visibility: nil, updatedAt: nil)
            ]
        }
        guard let nameWithOwner = shorthandRepositoryName(repo) else { return [] }
        return [GithubCloneProtocol.https, .ssh].map { proto in
            CloneChoice(
                id: "manual:\(proto.rawValue):\(nameWithOwner)", nameWithOwner: nameWithOwner,
                cloneURL: nameWithOwner, cloneProtocol: proto,
                description: "Clone \(nameWithOwner) via \(proto.rawValue.uppercased())",
                visibility: nil, updatedAt: nil)
        }
    }
}

#endif
