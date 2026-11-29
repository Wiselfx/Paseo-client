#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore
import SwiftUI

/// Auto-attaches forge issues and change requests whose URLs are typed or pasted into the
/// composer, upstream `packages/app/src/composer/forge-auto-attach.ts`.
///
/// Behaviour and gotchas carried over from upstream (and its history):
/// - A matching URL becomes an attachment pill after a 300 ms debounce
///   (`AUTO_ATTACH_DEBOUNCE_MS`, `2e8bced70`).
/// - Only URLs for the checkout's own remote count (`ForgeRefExtractor`): another host, another
///   repository, or a route grammar the remote's forge does not use is ignored.
/// - A ref already in the tray is never looked up or added twice — including the legacy
///   `github_pr` / `github_issue` attachments (`4a5716360`).
/// - Removing a pill records its ref for the rest of this composer's life
///   (`markForgeAttachmentRemoved`): editing the surrounding text does not put it back.
/// - A different workspace suppresses the refs already in the text, so a URL carried across a
///   target change is not attached to the new repo (`suppressRefsCarriedAcrossTargets`).
/// - Pills land in text order: a slow lookup for the first URL holds the second one back until
///   it settles (`drainOutcomes`). A link removed while its lookup is in flight is dropped when
///   the answer arrives (`isRefStillPresent`).
///
/// The composer's own body must not read the draft text (W1), so `ForgeAutoAttachHost` is a
/// zero-size view with its own body; it re-runs per keystroke while the composer does not.
@MainActor @Observable
final class ForgeAutoAttach {
    /// What one pass depends on. `text` keeps the pass current with the composer; the rest keys
    /// the task so a retarget, a reconnect or a tray change restarts the lookup.
    struct Input: Equatable, Sendable {
        var text: String
        var remoteUrl: String?
        var cwd: String
        var isConnected: Bool
        /// The forge refs already in the tray, `kind:number` (upstream's attachment key).
        var attachedKeys: [String]
    }

    /// Upstream's `AUTO_ATTACH_DEBOUNCE_MS`.
    static let debounce: Duration = .milliseconds(300)

    /// A lookup batch is in flight. Nothing on screen uses it today; it is the signal upstream's
    /// creation flow reads, kept here for the same consumers.
    private(set) var isResolving = false

    /// Refs the user removed (or carried across a target) that must not come back this session.
    private var removedKeys = Set<String>()
    private var previousCwd = ""
    /// The current `.task(id:)` pass; an older pass must not clear `isResolving` or add a pill.
    private var runToken = 0

    // MARK: Removal

    func markRemoved(_ item: ComposerAttachmentItem) {
        guard case .attached(let attachment) = item.phase else { return }
        markRemoved(attachment)
    }

    func markRemoved(_ attachment: AgentAttachment) {
        guard let key = Self.key(for: attachment) else { return }
        removedKeys.insert(key)
    }

    // MARK: One pass

    /// Extracts the refs the text names, waits the debounce, looks each up in order and adds the
    /// matching item while the text still names it. Called from `.task(id:)`, so a change cancels
    /// the previous pass.
    func refresh(
        input: Input,
        lookup: @MainActor (ForgeRef) async -> ForgeSearchItem?,
        add: @MainActor (AgentAttachment) -> Void
    ) async {
        runToken &+= 1
        let token = runToken

        // A different workspace means the URLs now name another repo: suppress what was typed
        // before the change instead of attaching it to the new checkout.
        if !previousCwd.isEmpty, !input.cwd.isEmpty, input.cwd != previousCwd {
            for ref in ForgeRefExtractor.extractForgeRefs(
                from: input.text, remoteUrl: input.remoteUrl)
            {
                removedKeys.insert(ref.key)
            }
        }
        previousCwd = input.cwd

        let attachedKeys = Set(input.attachedKeys)
        let candidates = ForgeRefExtractor.extractForgeRefs(
            from: input.text, remoteUrl: input.remoteUrl
        ).filter { !removedKeys.contains($0.key) && !attachedKeys.contains($0.key) }

        guard input.isConnected,
            !input.cwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !candidates.isEmpty
        else {
            finish(token)
            return
        }

        isResolving = true
        do {
            try await Task.sleep(for: Self.debounce)
        } catch {
            finish(token)
            return
        }
        guard token == runToken, !Task.isCancelled else {
            finish(token)
            return
        }

        for ref in candidates {
            guard token == runToken, !Task.isCancelled else { break }
            guard !removedKeys.contains(ref.key) else { continue }
            // Text edited while an earlier lookup was running: only attach a ref still named.
            let stillNamed = ForgeRefExtractor.extractForgeRefs(
                from: input.text, remoteUrl: input.remoteUrl
            ).contains { $0.key == ref.key }
            guard stillNamed else { continue }
            guard let item = await lookup(ref) else { continue }
            guard token == runToken, !Task.isCancelled else { break }
            guard item.number == ref.number, item.kind.matches(ref.kind) else { continue }
            guard !removedKeys.contains(ref.key) else { continue }
            guard !input.attachedKeys.contains(ref.key) else { continue }
            guard let attachment = item.asAttachment else { continue }
            add(attachment)
        }
        finish(token)
    }

    private func finish(_ token: Int) {
        guard token == runToken else { return }
        isResolving = false
    }

    /// Upstream's `attachmentKey`: the ref key for every forge attachment, including the legacy
    /// GitHub kinds. Nil for anything else in the tray.
    static func key(for attachment: AgentAttachment) -> String? {
        return switch attachment {
        case .forgeChangeRequest(let forge): "change_request:\(forge.number)"
        case .forgeIssue(let forge): "issue:\(forge.number)"
        case .githubPullRequest(let pull): "change_request:\(pull.number)"
        case .githubIssue(let issue): "issue:\(issue.number)"
        default: nil
        }
    }
}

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
            .task(id: current) { await attach(current) }
    }

    private func attach(_ input: ForgeAutoAttach.Input) async {
        guard let session else { return }
        await autoAttach.refresh(input: input) { ref in
            let result = await session.forgeSearch.search(
                cwd: input.cwd, query: String(ref.number))
            return result?.items.first {
                $0.number == ref.number && $0.kind.matches(ref.kind)
            }
        } add: { attachment in
            onAdd(attachment)
        }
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

private extension ForgeSearchItem.Kind {
    func matches(_ kind: ForgeRef.Kind) -> Bool {
        return switch (self, kind) {
        case (.changeRequest, .changeRequest), (.issue, .issue): true
        default: false
        }
    }
}
#endif
