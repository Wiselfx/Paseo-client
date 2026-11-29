#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The composer's auto-attach driver: a zero-size view that observes the draft text, the
/// checkout's remote and the tray, and runs `ForgeAutoAttach` from `.task(id:)`. Keeping the text
/// read in this body (not the composer's) is what stops a keystroke re-evaluating the composer
/// (W1): only this view re-runs.
struct ForgeAutoAttachHost: View {
    let autoAttach: ForgeAutoAttach
    let mode: ComposerMode
    let store: ConversationStore?
    let controller: ChatController?
    let draftHost: HostSession?
    let draftTray: DraftAttachmentTray
    let onAdd: @MainActor (AgentAttachment) -> Void

    var body: some View {
        let current = input
        Color.clear
            .frame(width: 0, height: 0)
            // Keyed without the tray so a pill landing does not restart the pass mid-batch; the
            // live `current` reads inside `refresh` still see it.
            .task(id: current.trigger) { await attach(current) }
    }

    private func attach(_ input: ForgeAutoAttach.Input) async {
        guard let session else { return }
        await autoAttach.refresh(
            input: input,
            current: { self.input },
            lookup: { ref in
                // Silent on failure, as upstream `fetchForgeRefSearch` is: this must not show in
                // the picker's shared error state.
                let result = await session.forgeSearch.search(
                    cwd: input.cwd, query: String(ref.number), recordsError: false)
                return result?.items.first {
                    $0.number == ref.number && $0.kind.matches(ref.kind)
                }
            },
            add: { attachment in onAdd(attachment) })
    }

    private var session: HostSession? { controller?.session ?? draftHost }

    private var input: ForgeAutoAttach.Input {
        let text = composerText
        return ForgeAutoAttach.Input(
            text: text,
            // Nothing to attach without text; skipping the workspace lookup keeps its observation
            // out of the common empty-composer case.
            remoteUrl: text.isEmpty ? nil : remoteURL,
            cwd: cwd,
            isConnected: isConnected,
            attachedKeys: attachedKeys)
    }

    private var composerText: String {
        switch mode {
        case .conversation: store?.draft ?? ""
        case .draft(let draft): draft.text
        }
    }

    private var cwd: String {
        switch mode {
        case .conversation: store?.agent?.cwd ?? ""
        case .draft(let draft): draft.cwd
        }
    }

    private var remoteURL: String? {
        guard let session else { return nil }
        let workspaceID: String?
        switch mode {
        case .conversation: workspaceID = store?.agent?.workspaceId
        case .draft(let draft): workspaceID = draft.workspaceId
        }
        guard let workspaceID else { return nil }
        // The directory row carries the remote once a git status has landed; an open checkout's
        // status is the same fact from the other source.
        if let remote = session.workspaceDirectory.workspace(id: workspaceID)?.gitRuntime?.remoteUrl,
            !remote.isEmpty
        {
            return remote
        }
        return session.existingCheckout(workspaceID)?.status?.remoteUrl
    }

    private var isConnected: Bool {
        guard let session else { return false }
        if case .connected = session.connection { return true }
        return false
    }

    private var attachedKeys: [String] {
        let items = controller?.trayItems ?? draftTray.items
        return items.compactMap { item -> String? in
            guard case .attached(let attachment) = item.phase else { return nil }
            return ForgeAutoAttach.key(for: attachment)
        }
    }
}

extension ForgeSearchItem.Kind {
    func matches(_ kind: ForgeRef.Kind) -> Bool {
        return switch (self, kind) {
        case (.changeRequest, .changeRequest), (.issue, .issue): true
        default: false
        }
    }
}
#endif
