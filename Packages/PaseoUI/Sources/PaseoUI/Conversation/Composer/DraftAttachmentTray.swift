#if canImport(UIKit)
import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PaseoStore

/// The draft composer's own attachment tray (D2 §3): there is no agent id to key the shared
/// `ComposerAttachmentStore` by yet, so a draft keeps its items here and uploads them through the
/// session's channel before the create request. File loading, the off-main image decode, the serial
/// upload pump and retry are the same shape as the store's, kept out of the view so they can be
/// driven without one.
///
/// Every task holds the tray weakly, and the tray cancels them when it is released (the draft
/// screen is gone): a load or an upload no longer runs on against the session's shared uploader and
/// writes into the state of a view that has left.
@MainActor @Observable
final class DraftAttachmentTray {
    private(set) var items: [ComposerAttachmentItem] = []
    /// What went wrong with a pick or a paste, shown under the field.
    var error: String?
    /// Review content the user removed, per scope. The workspace's published pill is kept out of
    /// this tray while it matches; a scope or content change drops the suppression (upstream keeps
    /// a suppressed key only while that attachment is present).
    private var dismissedReviews: [WorkspaceReviewDraftKey: WorkspaceReviewContent] = [:]

    /// The tray while creation is in flight: it comes back if the shell reports a failure
    /// (D2 §3). Never written after an `await`.
    private var stashed: [ComposerAttachmentItem] = []
    private var pump: Task<Void, Never>?
    private var loads: [Task<Void, Never>] = []
    /// The channel the pump's in-flight upload rides, so a released tray can stop it.
    private var activeUploader: ConversationUpload?

    isolated deinit {
        pump?.cancel()
        for load in loads { load.cancel() }
        activeUploader?.cancel()
    }

    // MARK: Adding

    /// The picker's files are read off the main actor (`PickedFileLoader`): a 40 MB file, or an
    /// iCloud file that still has to download, used to freeze this screen inside
    /// `Data(contentsOf:)`. Each tile is in the tray from the tap — `.decoding` also holds Send
    /// while the bytes load, so a tap cannot overtake the file.
    func addFiles(_ urls: [URL], session: HostSession) {
        // Every tile is in the tray from the tap, before any load starts: a later file cannot be
        // hidden behind an earlier one's await (iCloud can take seconds), so it is drawn now,
        // holds Send, and is in `stashForSubmission()`. `.decoding` also holds Send while the
        // bytes load, so a tap cannot overtake the file.
        let pending = urls.map { url in
            ComposerAttachmentItem(
                fileName: url.lastPathComponent, mimeType: "application/octet-stream",
                byteCount: 0, data: Data(), thumbnail: nil, phase: .decoding)
        }
        items.append(contentsOf: pending)
        loads.append(Task { [weak self] in
            for (url, item) in zip(urls, pending) {
                let name = item.fileName
                let loaded = await PickedFileLoader.load(url, maxBytes: ConversationUpload.maxBytes)
                guard let self else { return }
                switch loaded {
                case .success(let file):
                    // A tile the user removed while it loaded stays removed.
                    guard let index = items.firstIndex(where: { $0.id == item.id }) else {
                        continue
                    }
                    items[index].mimeType = file.mimeType
                    items[index].data = file.data
                    items[index].byteCount = file.data.count
                    items[index].phase = .pending
                case .failure(.unreadable):
                    items.removeAll { $0.id == item.id }
                    error = "Couldn't read \(name)."
                case .failure(.tooLarge):
                    items.removeAll { $0.id == item.id }
                    error = "\(name) is too large (50 MB max)."
                }
            }
            self?.startPump(session: session)
        })
    }

    /// A picked or pasted image: the `.decoding` tile now, the decode and downscale off main, then
    /// the upload.
    func addImage(_ data: Data, fileName: String, session: HostSession) {
        let item = ComposerAttachmentItem(
            fileName: fileName, mimeType: "image/jpeg", byteCount: data.count, data: Data(),
            thumbnail: nil, phase: .decoding)
        items.append(item)
        loads.append(Task { [weak self] in
            let processed = await ComposerImageProcessor.downscaledJPEG(data: data)
            guard let self, let index = items.firstIndex(where: { $0.id == item.id }) else {
                return
            }
            guard let processed else {
                items[index].phase = .failed("Couldn't read that image.")
                return
            }
            items[index].data = processed.data
            items[index].thumbnail = processed.image
            items[index].byteCount = processed.data.count
            items[index].phase = .pending
            startPump(session: session)
        })
    }

    /// A workspace file "Add to chat": the same no-upload text reference the conversation's tray
    /// stores, kept in the draft's own tray until the create request carries it.
    func addWorkspaceFile(_ file: WorkspaceFileAttachment) {
        let attachment = file.agentAttachment
        guard !items.contains(where: { $0.phase == .attached(attachment) }) else { return }
        items.append(
            ComposerAttachmentItem(
                fileName: file.fileName, mimeType: "text/plain", byteCount: 0, data: Data(),
                thumbnail: nil, phase: .attached(attachment)))
    }

    // MARK: Workspace review

    /// The review draft scopes this tray's review pill carries, captured by the composer before
    /// the send so a successful create can clear them (upstream clears the sent attachments).
    var reviewDraftKeys: Set<WorkspaceReviewDraftKey> {
        Set(items.compactMap(\.reviewDraftKey))
    }

    /// Mirrors the workspace's published review pill into this draft's tray. Upstream's draft
    /// composer subscribes to the same workspace attachment scope as agent composers. A nil pill
    /// (or a scope change) retires the previous one; a removed pill stays removed while its
    /// content is unchanged.
    func syncReview(_ pill: WorkspaceReviewPill?) {
        // One workspace review per draft: a switched scope replaces the previous pill.
        items.removeAll { item in
            guard let key = item.reviewDraftKey else { return false }
            return key != pill?.key
        }
        // Suppression only belongs while its attachment is the published one.
        guard let pill else {
            dismissedReviews = [:]
            return
        }
        for key in Array(dismissedReviews.keys) where key != pill.key {
            dismissedReviews[key] = nil
        }
        let content = WorkspaceReviewContent(pill.attachment)
        if dismissedReviews[pill.key] == content {
            items.removeAll { $0.reviewDraftKey == pill.key }
            return
        }
        // A changed attachment drops the stale suppression (upstream filters to the current key).
        dismissedReviews[pill.key] = nil
        if let index = items.firstIndex(where: { $0.reviewDraftKey == pill.key }) {
            items[index].phase = .attached(.review(pill.attachment))
        } else {
            items.append(
                ComposerAttachmentItem(
                    fileName: "Review", mimeType: pill.attachment.mimeType, byteCount: 0,
                    data: Data(), thumbnail: nil, phase: .attached(.review(pill.attachment)),
                    reviewDraftKey: pill.key))
        }
    }

    /// A forge issue/change request picked or auto-attached: no bytes and no upload, so the
    /// phase rides straight to the create request as a structured attachment.
    func addForge(_ attachment: AgentAttachment) {
        items.append(.forge(attachment))
    }

    // MARK: Changing

    func remove(_ id: UUID) {
        // A removed review pill stays dismissed for its exact content: the publisher must not put
        // it straight back.
        if let removed = items.first(where: { $0.id == id }),
            let key = removed.reviewDraftKey,
            case .attached(.review(let attachment)) = removed.phase
        {
            dismissedReviews[key] = WorkspaceReviewContent(attachment)
        }
        items.removeAll { $0.id == id }
    }

    func retry(_ id: UUID, session: HostSession) {
        setPhase(.pending, for: id)
        startPump(session: session)
    }

    // MARK: Creation hand-off

    /// The tray leaves the field before the hop, with a copy kept for a failed create: once the
    /// shell swaps the conversation in, this view's state is never written again (D2 §3).
    func stashForSubmission() {
        stashed = items
        items = []
    }

    /// Creation failed in the shell: the tray comes back. Anything attached in the meantime wins
    /// over the stash.
    func restoreStash() {
        guard !stashed.isEmpty else { return }
        if items.isEmpty { items = stashed }
        stashed = []
    }

    // MARK: Upload pump

    /// One upload at a time through the session's shared channel; the files ride the create
    /// request as `uploadedFile`s.
    private func startPump(session: HostSession) {
        guard pump == nil else { return }
        pump = Task { [weak self] in
            while !Task.isCancelled, let pending = self?.firstPending() {
                self?.setPhase(.uploading, for: pending.id)
                let uploader = session.fileUploader
                self?.activeUploader = uploader
                let result = await uploader.upload(
                    data: pending.data, fileName: pending.fileName, mimeType: pending.mimeType)
                guard let self else { return }
                activeUploader = nil
                guard let index = items.firstIndex(where: { $0.id == pending.id }) else {
                    continue
                }
                if let result {
                    items[index].phase = .done(result)
                } else {
                    items[index].phase = .failed(uploader.error ?? "The upload failed.")
                }
            }
            self?.pump = nil
        }
    }

    private func firstPending() -> ComposerAttachmentItem? {
        items.first { item in
            if case .pending = item.phase { true } else { false }
        }
    }

    private func setPhase(_ phase: ComposerAttachmentPhase, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].phase = phase
    }
}
#endif
