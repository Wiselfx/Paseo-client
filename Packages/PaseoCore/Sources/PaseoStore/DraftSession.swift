import Foundation
import Observation
import PaseoProtocol

/// The last agent settings picked for a new session on this host, so the next draft starts where
/// the last one left off (UX-SPEC §3.1: "Defaults are the last-used provider/model/mode for this
/// host"). In memory only: the daemon keeps per-provider form preferences upstream
/// (`paseo-reference/packages/app/src/hooks/use-agent-form-state.ts`), which this client does not
/// read, so a relaunch falls back to the catalogue's defaults.
public struct DraftPreferences: Equatable, Sendable {
    public var providerId: String?
    public var modelId: String?
    public var thinkingOptionId: String?
    public var modeId: String?

    public init(
        providerId: String? = nil, modelId: String? = nil, thinkingOptionId: String? = nil,
        modeId: String? = nil
    ) {
        self.providerId = providerId
        self.modelId = modelId
        self.thinkingOptionId = thinkingOptionId
        self.modeId = modeId
    }
}

/// A session that does not exist yet: a workspace plus the provider, model, thinking and mode its
/// agent will be created with, and the text typed so far (UX-SPEC §3).
///
/// The agent is created on the first send, with the prompt and attachments as its first turn
/// (upstream's draft tab: `paseo-reference/packages/app/src/screens/workspace/workspace-screen.tsx`,
/// `composer/draft/create-flow.ts`). Nothing here talks to a socket except `create`, which goes
/// through `AgentControlStore` like every other creation.
@MainActor @Observable
public final class DraftSession {
    /// The settings a create call carries, built once from the draft so a test can read them
    /// without a socket.
    public struct CreationArguments: Equatable, Sendable {
        public var workspaceId: String?
        public var cwd: String
        public var providerId: String
        public var modelId: String?
        public var modeId: String?
        public var thinkingOptionId: String?
        public var featureValues: [String: JSONValue]?
        public var systemPrompt: String?
    }

    /// The workspace the session will live in; nil when the host has no workspaces at all.
    public private(set) var workspaceId: String?
    public private(set) var cwd: String
    /// What the composer holds. Every change lands in the draft store as it is typed; the store
    /// coalesces its writes and flushes when the app goes to the background (R1.B).
    public var text = "" {
        didSet {
            guard text != oldValue else { return }
            let blank = DraftText.isBlank(text)
            if blank != textIsBlank { textIsBlank = blank }
            drafts?.editText(text, for: key)
        }
    }
    /// Whether the text holds only whitespace. Written only when it flips (see
    /// `ConversationStore.draftIsBlank`).
    public private(set) var textIsBlank = true
    /// This draft's own record key, one per draft tab, so two unsent drafts never overwrite each
    /// other (`Upstream: packages/app/src/stores/draft-keys.ts:1-12,36-45`).
    public let draftId: String
    /// Where the text and the picks are kept; nil for a draft that must stay in memory (tests).
    private let drafts: DraftStore?
    public private(set) var providerId: String?
    public private(set) var modelId: String?
    public private(set) var thinkingOptionId: String?
    public private(set) var modeId: String?
    /// The provider switches the created agent starts with: seeded by the caller, or written when
    /// the draft applies a saved profile. Sent on the create request alongside the other picks.
    public private(set) var featureValues: [String: JSONValue]?
    /// The system prompt the created agent starts with: written when the draft applies a saved
    /// profile (upstream's `applyProfile` sets `systemPrompt` on the new-agent form). Creation
    /// only — a live agent cannot change it.
    public private(set) var systemPrompt: String?
    /// A create RPC is in flight. Sends are ignored meanwhile.
    public private(set) var isCreating = false
    /// The last failure, shown above the composer. Cleared by the next send.
    public private(set) var error: String?
    /// The prompt shown as a pending bubble while the agent is created.
    public private(set) var pendingPrompt: String?
    public private(set) var preferences: DraftPreferences
    /// The operation key of a create that has not succeeded yet, with a fingerprint of the intent
    /// it belongs to. A retry of the same draft send reuses the key, so a create whose answer was
    /// lost joins the daemon's in-flight operation instead of making a second agent; a changed
    /// prompt or picker starts a new operation, because the daemon (and upstream's client) reject
    /// a reused key with a different intent (`packages/client/src/creation/index.ts:120-130`).
    private var pendingCreation: (key: String, fingerprint: String)?

    public init(
        workspaceId: String?, cwd: String, preferences: DraftPreferences = DraftPreferences(),
        featureValues: [String: JSONValue]? = nil, systemPrompt: String? = nil,
        draftId: String? = nil,
        drafts: DraftStore? = nil
    ) {
        self.workspaceId = workspaceId
        self.cwd = cwd
        self.preferences = preferences
        self.featureValues = featureValues
        self.systemPrompt = systemPrompt
        self.draftId = draftId ?? Self.makeDraftId()
        self.drafts = drafts
        // Reading happens here, before the composer is built: the field starts with the saved
        // text instead of filling in under the user's first keystroke.
        // `Upstream: packages/app/src/composer/draft/input-draft.ts:240-255`.
        if let saved = drafts?.input(for: key) { text = saved.text }
        textIsBlank = DraftText.isBlank(text)
    }

    /// A fresh draft tab's key. `Upstream: packages/app/src/stores/draft-keys.ts:7-9`.
    public static func makeDraftId() -> String { "draft_\(UUID().uuidString)" }

    /// The draft's record key in the store.
    public var key: String { DraftKey.draft(draftId) }

    /// True once the draft's prompt became an agent. Leaving then never asks to discard.
    public private(set) var isSent = false

    /// The agent exists now: the draft is spent, and its record is finished on disk.
    /// `Upstream: packages/app/src/composer/draft/workspace-tab.tsx:466`.
    public func markSent() {
        isSent = true
        drafts?.markSent(key)
    }

    /// The user confirmed discarding this draft: its record is abandoned (input emptied,
    /// metadata cleared) so the text can never reappear. A sent draft is left alone.
    /// `Upstream: packages/app/src/workspace-tabs/close/internal/command.ts` (dc66f296da).
    public func discard() { drafts?.abandon(key) }

    // MARK: Seeding

    /// Picks the provider, model, thinking and mode to start from: the last-used ones when the
    /// catalogue still offers them, else the first available provider and its defaults. Safe to
    /// call again when the catalogue arrives late.
    public func seed(catalog: AgentControlStore) {
        let available = catalog.readyProviders
        guard !available.isEmpty else { return }
        let remembered = preferences.providerId.flatMap { id in
            available.first { $0.provider == id }
        }
        let provider = remembered?.provider ?? available[0].provider
        providerId = provider
        let lastUsed = remembered != nil

        let models = catalog.models(forProvider: provider)
        let rememberedModel = lastUsed ? preferences.modelId : nil
        modelId =
            rememberedModel.flatMap { id in models.first { $0.id == id }?.id }
            ?? catalog.defaultModel(forProvider: provider)?.id

        let rememberedThinking = lastUsed ? preferences.thinkingOptionId : nil
        let options = modelId.map {
            catalog.thinkingOptions(forProvider: provider, modelId: $0)
        } ?? []
        thinkingOptionId =
            rememberedThinking.flatMap { id in options.first { $0.id == id }?.id }
            ?? defaultThinking(catalog: catalog, provider: provider, modelId: modelId)

        let modes = catalog.modes(forProvider: provider)
        let rememberedMode = lastUsed ? preferences.modeId : nil
        modeId =
            rememberedMode.flatMap { id in modes.first { $0.id == id }?.id }
            ?? catalog.provider(provider)?.defaultModeId
            ?? modes.first?.id
    }

    /// The model's own default level when there is one, else the provider default (nil = the
    /// provider's choice, which the create request omits).
    private func defaultThinking(
        catalog: AgentControlStore, provider: String, modelId: String?
    ) -> String? {
        guard let modelId else { return nil }
        return catalog.models(forProvider: provider)
            .first(where: { $0.id == modelId })?.defaultThinkingOptionId
    }

    // MARK: Picks

    /// Switching provider restores that provider's last picks when the catalogue still offers
    /// them, else its defaults: the models are not shared between providers.
    /// `Upstream: packages/app/src/create-agent-preferences/preferences.ts:5-24,196-227`.
    public func selectProvider(_ id: String, catalog: AgentControlStore) {
        providerId = id
        let remembered = drafts?.formPreferences.providerPreferences[id]
        let models = catalog.models(forProvider: id)
        modelId =
            remembered?.model.flatMap { rememberedModel in
                models.first { $0.id == rememberedModel }?.id
            } ?? catalog.defaultModel(forProvider: id)?.id
        let options = modelId.map {
            catalog.thinkingOptions(forProvider: id, modelId: $0)
        } ?? []
        thinkingOptionId =
            remembered?.thinking(for: modelId).flatMap { rememberedThinking in
                options.first { $0.id == rememberedThinking }?.id
            } ?? defaultThinking(catalog: catalog, provider: id, modelId: modelId)
        modeId =
            remembered?.mode.flatMap { rememberedMode in
                catalog.modes(forProvider: id).first { $0.id == rememberedMode }?.id
            } ?? catalog.provider(id)?.defaultModeId ?? catalog.modes(forProvider: id).first?.id
        recordPreferences()
    }

    /// A new model carries its own thinking options; the level resets to the model's default.
    public func selectModel(_ id: String, catalog: AgentControlStore) {
        modelId = id
        thinkingOptionId = defaultThinking(
            catalog: catalog, provider: providerId ?? "", modelId: id)
        recordPreferences()
    }

    public func selectThinking(_ id: String?) {
        thinkingOptionId = id
        recordPreferences()
    }

    public func selectMode(_ id: String?) {
        modeId = id
        recordPreferences()
    }

    /// Replaces the provider switches a created agent starts with. Applying a profile sets its
    /// stored options here (empty clears any earlier ones); the draft's own picks never change
    /// them, so the next create request carries whatever the profile named.
    public func applyProfileOptions(_ options: [String: JSONValue]?) {
        featureValues = (options?.isEmpty == false) ? options : nil
    }

    /// The creation-only system prompt a saved profile names. A later profile with no prompt
    /// clears it, mirroring upstream `applyProfile` setting the field unconditionally.
    public func applyProfileSystemPrompt(_ prompt: String?) {
        let trimmed = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        systemPrompt = trimmed.isEmpty ? nil : trimmed
    }

    /// Moves the draft to another workspace; the settings stay.
    public func move(toWorkspace workspaceId: String, cwd: String) {
        self.workspaceId = workspaceId
        self.cwd = cwd
    }

    public func clearError() {
        error = nil
    }

    private func recordPreferences() {
        preferences = DraftPreferences(
            providerId: providerId, modelId: modelId, thinkingOptionId: thinkingOptionId,
            modeId: modeId)
        // The next new-session draft on this host opens with these picks.
        // `Upstream: packages/app/src/create-agent-preferences/preferences.ts:196-227`.
        if let providerId {
            drafts?.recordSelection(
                provider: providerId, model: modelId, mode: modeId, thinking: thinkingOptionId)
        }
    }

    // MARK: Creation

    /// True when a send can create the agent: a provider with a model, and something to say.
    public func canSend(hasAttachments: Bool) -> Bool {
        guard !isCreating, providerId != nil, modelId != nil else { return false }
        return hasAttachments || !textIsBlank
    }

    /// What the create request will carry, or nil while the catalogue still owes a provider.
    public var creationArguments: CreationArguments? {
        guard let providerId, let modelId else { return nil }
        return CreationArguments(
            workspaceId: workspaceId, cwd: cwd, providerId: providerId, modelId: modelId,
            modeId: modeId, thinkingOptionId: thinkingOptionId, featureValues: featureValues,
            systemPrompt: systemPrompt)
    }

    /// Creates the agent with the prompt as its first turn. On failure the text comes back into
    /// the composer and `error` explains why (UX-SPEC §3.2); on success the draft is spent and
    /// the caller navigates to `agentId`.
    public func create(
        using catalog: AgentControlStore, attachments: [AgentAttachment]? = nil
    ) async -> String? {
        guard !isCreating else { return nil }
        guard let arguments = creationArguments else {
            error = "This host reports no available provider."
            return nil
        }
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty || !(attachments ?? []).isEmpty else { return nil }

        isCreating = true
        error = nil
        // One operation key per intent: kept across a failed attempt, replaced when the draft
        // changes so the retry is a retry and an edit is a new create.
        let fingerprint = creationFingerprint(arguments, prompt: prompt, attachments: attachments)
        let creationKey: String
        if let pendingCreation, pendingCreation.fingerprint == fingerprint {
            creationKey = pendingCreation.key
        } else {
            creationKey = UUID().uuidString
            pendingCreation = (creationKey, fingerprint)
        }
        // The prompt leaves the field at once: it is the pending bubble now (UX-SPEC §3.2).
        pendingPrompt = prompt.isEmpty ? nil : prompt
        text = ""
        defer { isCreating = false }

        let agentId = await catalog.createAgent(
            cwd: arguments.cwd,
            workspaceId: arguments.workspaceId,
            provider: arguments.providerId,
            model: arguments.modelId,
            modeId: arguments.modeId,
            thinkingOptionId: arguments.thinkingOptionId,
            featureValues: arguments.featureValues,
            prompt: prompt.isEmpty ? nil : prompt,
            systemPrompt: arguments.systemPrompt,
            attachments: attachments,
            idempotencyKey: creationKey)

        guard let agentId else {
            // Back to the draft with the text intact, unless the user has started something new.
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                let pending = pendingPrompt
            {
                text = pending
            }
            pendingPrompt = nil
            error = catalog.actionError ?? "The daemon could not create the agent."
            return nil
        }
        pendingCreation = nil
        // The pending bubble stays: the shell swaps the conversation in next, and clearing it
        // here would bring the hero back for the frames before the swap. The draft is spent.
        return agentId
    }

    /// What the create request will say, so a retry with the same draft reuses its key and an edit
    /// does not. Mirrors upstream's operation fingerprint (`creation/index.ts:120-130`).
    private func creationFingerprint(
        _ arguments: CreationArguments, prompt: String, attachments: [AgentAttachment]?
    ) -> String {
        [
            arguments.workspaceId ?? "", arguments.cwd, arguments.providerId,
            arguments.modelId ?? "", arguments.modeId ?? "", arguments.thinkingOptionId ?? "",
            arguments.featureValues.map { String($0.hashValue) } ?? "",
            arguments.systemPrompt ?? "",
            prompt, attachments.map { String($0.hashValue) } ?? "",
        ].joined(separator: "\u{1F}")
    }
}

/// The one blank test the composer's stores share: whitespace and newlines only. Stops at the first
/// visible character, so a keystroke into a long draft costs O(1).
public enum DraftText {
    public static func isBlank(_ text: String) -> Bool {
        !text.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
    }
}
