#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// The "Files" page of the workspace panel (`WorkspacePanel`): a real navigation stack of
/// folders, so the system back button and the edge swipe pop one level at a time.
struct WorkspaceFilesView: View {
    let checkout: CheckoutStore
    /// A `?open=file:` link's path while the panel is already on Files; the page's first mount
    /// reads the saved location instead, so a stale request never reopens a closed file.
    var initialFile: String?

    /// Restored from `WorkspaceFilesLocation`, so the page reopens where it was left.
    @State private var path: [FilePathItem]
    /// The file pushed on top of the folder stack.
    @State private var openFile: String?
    /// Workspace-relative path of a file the Files page should flash and scroll to
    /// ("Reveal in Files page" from the viewer); consumed by the containing directory page.
    @State private var revealTarget: String?
    @Environment(\.shellDrawer) private var shellDrawer

    private var files: WorkspaceFiles { checkout.files }

    init(checkout: CheckoutStore, initialFile: String? = nil) {
        self.checkout = checkout
        self.initialFile = initialFile
        let saved = WorkspaceFilesLocation.load(checkout.workspaceId)
        _path = State(initialValue: saved.stack.map(FilePathItem.init(path:)))
        // A link's own path wins on the first mount; the shell has already written it to the
        // saved location too, so this only covers a mount that outruns that write.
        _openFile = State(initialValue: initialFile ?? saved.openFile)
    }

    var body: some View {
        NavigationStack(path: $path) {
            directoryList(path: "")
                .navigationDestination(for: FilePathItem.self) { item in
                    directoryList(path: item.path)
                }
                .navigationDestination(item: $openFile) { relPath in
                    WorkspaceFileViewer(
                        checkout: checkout, relPath: relPath,
                        onBack: { openFile = nil },
                        backLabel: backLabel(for: relPath), onReveal: { reveal(relPath: relPath) })
                    .id(relPath)
                    // The viewer draws no canvas of its own; it must sit on the panel's, not on
                    // the window's black (E2 §5).
                    .background(Palette.panel)
                }
                // The panel header already owns the back chevron and the workspace title.
                .toolbarVisibility(.hidden, for: .navigationBar)
        }
        // The Files page and every pushed folder/file share the panel canvas (E2 §5): without
        // this the window's black shows through in dark and pure black.
        .background(Palette.panel)
        .onAppear { syncDrawerBack() }
        .onChange(of: path) { _, _ in
            syncDrawerBack()
            rememberLocation()
        }
        .onChange(of: openFile) { _, _ in
            syncDrawerBack()
            rememberLocation()
        }
        // A workspace `?open=file:` link can arrive while this page is already on screen.
        .onChange(of: initialFile) { _, file in
            guard let file, file != openFile else { return }
            openFile = file
        }
        .onDisappear {
            shellDrawer?.panelHandlesBack = false
            shellDrawer?.panelPopOne = nil
            WorkspaceFilesLocation.flush(checkout.workspaceId)
        }
    }

    /// Tells the shell how Back behaves here. The edge swipe is the shell's only while the stack
    /// is at its root (a file is a terminal destination; only folders make it "deeper" for the
    /// swipe). The header's chevron pops one page, file or folder, and closes the panel only
    /// when nothing is pushed.
    private func syncDrawerBack() {
        shellDrawer?.panelHandlesBack = !path.isEmpty
        shellDrawer?.panelPopOne = path.isEmpty && openFile == nil ? nil : { popOnePage() }
    }

    private func popOnePage() {
        if openFile != nil {
            openFile = nil
        } else if !path.isEmpty {
            path.removeLast()
        }
    }

    private func rememberLocation() {
        WorkspaceFilesLocation.setStack(
            path.map(\.path), openFile: openFile, in: checkout.workspaceId)
    }

    /// Pop the file off the stack; the containing directory page stays and consumes
    /// `revealTarget` to flash the row.
    private func reveal(relPath: String) {
        openFile = nil
        revealTarget = relPath
    }

    private func directoryList(path: String) -> some View {
        WorkspaceFilesDirectoryList(
            checkout: checkout, relPath: path,
            onBack: self.path.isEmpty ? nil : { self.path.removeLast() },
            onOpenDirectory: { folder in
                self.path.append(FilePathItem(path: folder))
            },
            onOpenFile: { file in
                openFile = file
            },
            revealTarget: revealTarget,
            onRevealConsumed: { revealTarget = nil })
    }

    /// The folder a file lives in, as the back label; "Files" at the root.
    private func backLabel(for path: String) -> String {
        let containing = WorkspaceFileFormat.containingDirectory(path)
        guard !containing.isEmpty else { return "Files" }
        return WorkspaceFileFormat.lastComponent(containing)
    }
}
#endif
