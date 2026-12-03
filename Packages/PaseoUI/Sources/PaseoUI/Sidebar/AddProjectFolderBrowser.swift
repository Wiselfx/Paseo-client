#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// A host folder browser for Add project: lists the host's folders under one path and walks into
/// them. The header is a typed path, so `~`, a POSIX path, a Windows drive or a UNC share can be
/// reached even when the current folder has no parent row (for example `~`).
///
/// The daemon classifies a symlink as a file (`file-explorer/service.ts` uses
/// `dirent.isDirectory()`), so a folder reached through a link is not listed. Type the link's
/// own address in the header to enter it.
struct AddProjectFolderBrowser: View {
    let directory: WorkspaceDirectory
    let title: String
    var onChoose: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentPath: String
    /// The editable copy of `currentPath`: typing must not reload on every keystroke.
    @State private var typedPath: String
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
        _typedPath = State(initialValue: startPath)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                pathField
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
                        folderRows
                    }
                }
            }
            .padding(.bottom, Space.lg)
        }
        .navigationTitle(title)
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) {
                    onChoose(currentPath)
                    dismiss()
                } label: {
                    Text("Use this folder")
                }
                .disabled(phase != .ready)
            }
        }
        // The connection generation is part of the key: a listing that failed while the host was
        // away retries when it returns, and one started while connecting waits in the store.
        .task(id: ConnectionGenerationKey(
            value: currentPath, generation: directory.connectionGeneration)
        ) {
            await load()
        }
        .onChange(of: currentPath) { _, path in
            typedPath = path
        }
    }

    /// The address being browsed, editable so the whole host is reachable; Return walks to it.
    private var pathField: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "folder")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField(
                "Folder path", text: $typedPath,
                prompt: Text("~ or /srv/app").foregroundStyle(Palette.tertiaryInk)
            )
            .font(.paseo(.code))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .onSubmit(goToTypedPath)
        }
        .padding(.horizontal, Space.md)
        .frame(minHeight: 44)
        .background(Palette.chip, in: .capsule)
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.md)
    }

    private var folderRows: some View {
        // A host folder can hold thousands of children; build only the rows on screen.
        LazyVStack(spacing: 0) {
            if let parent = parentDirectory(of: currentPath) {
                parentRow(parent)
                if !folders.isEmpty { RowDivider() }
            }
            ForEach(folders, id: \.self) { name in
                // One fixed container per element, so the lazy stack never has to count rows.
                VStack(spacing: 0) {
                    ListRow(
                        title: name, systemImage: "folder", accessory: .chevron
                    ) {
                        currentPath = joinDirectoryPath(currentPath, name)
                    }
                    if name != folders.last { RowDivider() }
                }
            }
        }
        .background(Palette.panel, in: .rect(cornerRadius: Radius.group))
        .padding(.horizontal, Space.lg)
    }

    private func parentRow(_ parent: String) -> some View {
        ListRow(title: "..", systemImage: "arrow.up.left", accessory: .chevron) {
            currentPath = parent
        }
        // VoiceOver would otherwise read the literal "dot dot".
        .accessibilityLabel("Parent folder")
    }

    private func goToTypedPath() {
        let target = typedPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        if target == currentPath {
            // Return on the displayed folder retries a failed listing.
            Task { await load() }
        } else {
            currentPath = target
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
#endif
