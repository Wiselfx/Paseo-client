#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// Add a project: paste a path to an existing folder, or clone a repository from GitHub
/// (repository search, debounced; destination field; progress state). Both paths end in the new
/// project's workspace being ready: the clone flow creates a `.local` workspace for the freshly
/// registered project before dismissing.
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
    @State private var selected: GithubRepository?
    @State private var destination = ""
    @State private var cloneProtocol: GithubCloneProtocol = .https
    @State private var searchTask: Task<Void, Never>?
    @State private var isBrowsingFolders = false
    @State private var folderName = ""
    @State private var location = ""
    @State private var isBrowsingLocation = false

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
        }
    }

    /// The bar's one button: add a folder, or clone the picked repository.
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
                .buttonStyle(.plain)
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
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                RowDivider()
                ListRow(
                    title: "Browse folders", systemImage: "folder", accessory: .chevron
                ) {
                    isBrowsingFolders = true
                }
                .disabled(directory.isAddingProject)
            }
            Text("The host registers an existing folder as a project. Nothing is created on disk.")
                .font(.paseo(.caption))
                .foregroundStyle(Palette.captionInk)
                .padding(.leading, 4)
            if let actionError = directory.actionError {
                InlineBanner(.failure, title: actionError)
            }
        }
        .navigationDestination(isPresented: $isBrowsingFolders) {
            AddProjectFolderBrowser(
                directory: directory, startPath: browseStartPath, title: "Choose folder"
            ) { folder in
                path = folder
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
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                RowDivider()
                Button {
                    isBrowsingLocation = true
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
                .buttonStyle(.plain)
                .accessibilityLabel("Location, \(effectiveLocation)")
                .disabled(!directory.supportsCreateDirectory || directory.isCreatingProjectDirectory)
            }
            if directory.supportsCreateDirectory {
                Text("Creates “\(newFolderDestination)” on the host and registers it as a project.")
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.captionInk)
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
        .navigationDestination(isPresented: $isBrowsingLocation) {
            AddProjectFolderBrowser(
                directory: directory, startPath: locationStartPath, title: "Choose location"
            ) { chosen in
                location = chosen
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
        else { return }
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
        guard let project = await directory.addProject(cwd: target) else { return }
        onDone("Added \(project.projectCustomName ?? project.projectDisplayName)")
        dismiss()
    }

    // MARK: GitHub mode

    private var githubMode: some View {
        VStack(alignment: .leading, spacing: 12) {
            if canSearch {
                searchField
            } else {
                Text("This host cannot search GitHub repositories.")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.vertical, 24)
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
                "Search repositories", text: $search,
                prompt: Text("Search repositories…").foregroundStyle(Palette.tertiaryInk)
            )
            .font(.paseo(.body))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onChange(of: search) { _, query in scheduleSearch(query) }
            if searchState == .searching {
                InlineProgress()
            } else if !search.isEmpty {
                Button {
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
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Palette.chip, in: .capsule)
        .padding(.top, 2)
    }

    @ViewBuilder private var resultsSection: some View {
        switch searchState {
        case .idle:
            Text("Search your repositories to clone one.")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.captionInk)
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
        if !results.isEmpty {
            RowGroup {
                ForEach(results.enumerated(), id: \.element.id) { index, repo in
                    resultRow(repo)
                    if index < results.count - 1 { RowDivider() }
                }
            }
        }
    }

    private func resultRow(_ repo: GithubRepository) -> some View {
        Button {
            selected = repo
            destination = defaultDestination(for: repo)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(repo.nameWithOwner)
                        .font(.paseo(.callout, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if repo.visibility == .private {
                        Text("Private")
                            .font(.paseo(.caption2, weight: .semibold))
                            .foregroundStyle(Palette.secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Palette.chip, in: .capsule)
                    }
                    Spacer(minLength: 4)
                    Text(WorkspaceFileFormat.relativeModified(repo.updatedAt))
                        .font(.paseo(.caption2))
                        .foregroundStyle(Palette.tertiaryInk)
                }
                if let description = repo.description, !description.isEmpty {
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
        .buttonStyle(.plain)
        .accessibilityLabel("\(repo.nameWithOwner), select")
        .paseoFeedback(.selection, trigger: selected == repo) { _, new in new }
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
                .buttonStyle(.plain)
                .accessibilityLabel("Back to search results")
            }
            if let selected {
                HStack(spacing: 6) {
                    Image(systemName: "shippingbox")
                        .font(.glyph(.regular))
                        .foregroundStyle(Palette.secondaryInk)
                    Text(selected.nameWithOwner)
                        .font(.paseo(.callout, weight: .medium))
                        .lineLimit(1)
                }
            }
            RowGroup {
                HStack(spacing: 12) {
                    Text("Into")
                        .font(.paseo(.callout))
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    TextField(
                        "Into", text: $destination,
                        prompt: Text("~/src/repo").foregroundStyle(Palette.secondaryInk)
                    )
                    .font(.paseo(.code))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                RowDivider()
                HStack {
                    Text("Protocol")
                        .font(.paseo(.callout))
                    Spacer(minLength: 8)
                    Picker("Protocol", selection: $cloneProtocol) {
                        Text("HTTPS").tag(GithubCloneProtocol.https)
                        Text("SSH").tag(GithubCloneProtocol.ssh)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
            }
            if let actionError = directory.actionError {
                InlineBanner(.failure, title: actionError)
            }
        }
    }


    private func canCloneRepository(_ repository: GithubRepository) -> Bool {
        !directory.isCloning
            && !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !repository.nameWithOwner.isEmpty
    }

    private func clone(_ repository: GithubRepository) async {
        let target = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        guard
            let project = await directory.cloneGithubProject(
                repo: repository.nameWithOwner, into: target, protocol: cloneProtocol)
        else { return }
        // The clone produced a project but no workspace; register the local checkout so there is
        // somewhere to land. Failure to do so is not fatal — the project itself was added.
        let created = await directory.createWorkspace(in: project, source: .local)
        let name = project.projectCustomName ?? project.projectDisplayName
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

    private func defaultDestination(for repo: GithubRepository) -> String {
        let parents = suggestedParents()
        guard let first = parents.first else { return repo.name }
        return first + "/" + repo.name
    }

    /// Parents of known projects, then home-relative candidates.
    private func suggestedParents() -> [String] {
        var parents: [String] = []
        var used = Set<String>()
        for project in directory.projects {
            let root = project.projectRootPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !root.isEmpty else { continue }
            let parent = (root as NSString).deletingLastPathComponent
            guard !parent.isEmpty, used.insert(parent).inserted else { continue }
            parents.append(parent)
        }
        for fallback in ["~/src", "~/Developer", "~/projects", "~"]
        where used.insert(fallback).inserted {
            parents.append(fallback)
        }
        return parents
    }
}

/// A host folder browser for Add project: lists the host's folders under one path and walks into
/// them. The daemon resolves `~`, POSIX and Windows paths against its own filesystem.
private struct AddProjectFolderBrowser: View {
    let directory: WorkspaceDirectory
    let title: String
    var onChoose: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentPath: String
    @State private var folders: [String] = []
    @State private var phase: Phase = .loading
    @State private var error: String?

    private enum Phase: Equatable { case loading, ready, failed }

    init(
        directory: WorkspaceDirectory, startPath: String, title: String,
        onChoose: @escaping (String) -> Void
    ) {
        self.directory = directory
        self.title = title
        self.onChoose = onChoose
        _currentPath = State(initialValue: startPath)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                Text(currentPath)
                    .font(.paseo(.code))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.lg)
                    .padding(.top, Space.md)
                switch phase {
                case .loading:
                    InlineProgress()
                        .frame(maxWidth: .infinity)
                        .padding(.top, Space.xl)
                case .failed:
                    if let error {
                        InlineBanner(.failure, title: error)
                            .padding(.horizontal, Space.lg)
                    }
                    if let parent = parentDirectory(of: currentPath) {
                        RowGroup { parentRow(parent) }
                            .padding(.horizontal, Space.lg)
                    }
                case .ready:
                    if folders.isEmpty && parentDirectory(of: currentPath) == nil {
                        Text("No folders here.")
                            .font(.paseo(.callout))
                            .foregroundStyle(Palette.secondaryInk)
                            .frame(maxWidth: .infinity)
                            .padding(.top, Space.xl)
                    } else {
                        RowGroup {
                            if let parent = parentDirectory(of: currentPath) {
                                parentRow(parent)
                                if !folders.isEmpty { RowDivider() }
                            }
                            ForEach(folders.indices, id: \.self) { index in
                                ListRow(
                                    title: folders[index], systemImage: "folder",
                                    accessory: .chevron
                                ) {
                                    currentPath = joinDirectoryPath(currentPath, folders[index])
                                }
                                if index < folders.count - 1 { RowDivider() }
                            }
                        }
                        .padding(.horizontal, Space.lg)
                    }
                }
            }
            .padding(.bottom, Space.lg)
        }
        .navigationTitle(title)
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Use this folder") {
                    onChoose(currentPath)
                    dismiss()
                }
                .disabled(phase != .ready)
            }
        }
        .task(id: currentPath) {
            await load()
        }
    }

    private func parentRow(_ parent: String) -> some View {
        ListRow(title: "..", systemImage: "arrow.up.left", accessory: .chevron) {
            currentPath = parent
        }
    }

    @MainActor private func load() async {
        phase = .loading
        error = nil
        do {
            let names = try await directory.listFolders(in: currentPath)
            guard !Task.isCancelled else { return }
            folders = names
            phase = .ready
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            phase = .failed
        }
    }
}

/// Whether `path` is an address the daemon can open: POSIX absolute, `~`, a Windows drive root or
/// a UNC share. Mirrors upstream `isOpenableProjectPath`.
private func isOpenableProjectPath(_ path: String) -> Bool {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") || trimmed.hasPrefix("\\\\") {
        return true
    }
    return trimmed.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil
}

/// The folder that holds `path`. A root keeps its separator: `C:\repo` gives `C:\`, `.` is not a
/// share root. Mirrors upstream `parentDirectory`.
private func parentDirectory(of path: String) -> String? {
    var trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.count > 1, trimmed.hasSuffix("/") || trimmed.hasSuffix("\\") {
        trimmed.removeLast()
    }
    // A share root (\\server\share) has no parent folder.
    if trimmed.hasPrefix("\\\\") {
        let parts = trimmed.dropFirst(2).split(whereSeparator: { $0 == "/" || $0 == "\\" })
        if parts.count == 2 { return nil }
    }
    guard let separator = trimmed.lastIndex(where: { $0 == "/" || $0 == "\\" }) else {
        return nil
    }
    let parent = String(trimmed[..<separator])
    if parent.isEmpty || isDriveRoot(parent) {
        return String(trimmed[...separator])
    }
    return parent
}

private func isDriveRoot(_ path: String) -> Bool {
    guard path.count == 2, path.last == ":" else { return false }
    return path.first?.isLetter == true
}

/// Joins a parent directory and a child name with the parent's separator. Mirrors upstream
/// `joinDirectoryPath`.
private func joinDirectoryPath(_ parent: String, _ name: String) -> String {
    let separator = parent.contains("\\") && !parent.contains("/") ? "\\" : "/"
    var base = parent
    while base.hasSuffix("/") || base.hasSuffix("\\") { base.removeLast() }
    return base + separator + name
}

/// Why a typed folder name cannot be created; nil when it is empty or valid. Mirrors upstream
/// `validateNewFolderName`, which the daemon enforces again.
private func validateNewFolderName(_ name: String) -> String? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed == "." || trimmed == ".." { return "Enter a folder name" }
    if trimmed.contains("/") || trimmed.contains("\\") {
        return "Use a name without slashes"
    }
    if trimmed.range(of: #"^[A-Za-z]:"#, options: .regularExpression) != nil {
        return "Use a name without a drive letter"
    }
    return nil
}
#endif
