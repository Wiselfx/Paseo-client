#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore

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
/// - Pills land in text order: one debounce, then each lookup in turn (`drainOutcomes`). A link
///   deleted, retargeted, removed or already attached while its lookup is in flight is dropped
///   when the answer arrives (`isRefStillPresent` / `isSameLookupTarget`).
///
/// The composer's own body must not read the draft text (W1), so `ForgeAutoAttachHost` is a
/// zero-size view with its own body; it re-runs per keystroke while the composer does not.
@MainActor @Observable
final class ForgeAutoAttach {
    /// What one pass depends on. `text` keeps the pass current with the composer; the rest keys
    /// the task so a retarget or a reconnect restarts the lookup.
    struct Input: Equatable, Sendable {
        var text: String
        var remoteUrl: String?
        var cwd: String
        var isConnected: Bool
        /// The forge refs already in the tray, `kind:number` (upstream's attachment key). Only
        /// narrows the first candidates; the tray is re-read live before and after each lookup.
        var attachedKeys: [String]

        /// What `.task(id:)` restarts on. `attachedKeys` is deliberately left out: a pill that
        /// lands changes the tray, and restarting would re-run the debounce for every URL in a
        /// multi-link paste. `refresh`'s live reads already see the new pill.
        var trigger: Trigger {
            Trigger(text: text, remoteUrl: remoteUrl, cwd: cwd, isConnected: isConnected)
        }

        struct Trigger: Equatable, Sendable {
            var text: String
            var remoteUrl: String?
            var cwd: String
            var isConnected: Bool
        }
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
    /// the previous pass. `current` reads the live composer state: `input` is the pass-start
    /// snapshot, so it cannot show a URL deleted, or a pill attached another way, mid-flight.
    func refresh(
        input: Input,
        current: @MainActor () -> Input,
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
            // Before the lookup: the pass' `input` is a snapshot, so only a live read can show
            // that the URL was deleted, the target moved, or the pill arrived another way.
            let before = current()
            guard before.cwd == input.cwd, before.remoteUrl == input.remoteUrl,
                Self.isStillNamed(ref, in: before), !before.attachedKeys.contains(ref.key)
            else { continue }
            guard let item = await lookup(ref) else { continue }
            guard token == runToken, !Task.isCancelled else { break }
            guard item.number == ref.number, item.kind.matches(ref.kind) else { continue }
            // After the await (upstream `isRefStillPresent` / `isSameLookupTarget`): the text
            // may have lost the URL, the user may have removed the pill, or it may already be
            // attached — any of which drops this outcome.
            let after = current()
            guard after.cwd == input.cwd, after.remoteUrl == input.remoteUrl,
                !removedKeys.contains(ref.key), Self.isStillNamed(ref, in: after),
                !after.attachedKeys.contains(ref.key)
            else { continue }
            guard let attachment = item.asAttachment else { continue }
            add(attachment)
        }
        finish(token)
    }

    private func finish(_ token: Int) {
        guard token == runToken else { return }
        isResolving = false
    }

    private static func isStillNamed(_ ref: ForgeRef, in input: Input) -> Bool {
        ForgeRefExtractor.extractForgeRefs(from: input.text, remoteUrl: input.remoteUrl)
            .contains { $0.key == ref.key }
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
#endif
