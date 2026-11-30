import Foundation
import Observation
import PaseoProtocol

/// Where a notification tap should go. Kept in PaseoCore so the app and the UI can pass it
/// without either importing the other. A terminal target names its workspace when known; an
/// agent target deliberately ignores any workspace hint (the agent can move after the event).
public struct AttentionTarget: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case agent
        case terminal
        /// A notification a plugin asked its daemon to deliver. A tap has nowhere to go in this
        /// client (it never renders plugin UI), but the notification still respects the switches.
        case plugin
    }

    public let kind: Kind
    public let agentId: String?
    /// The daemon that owns the target. Agent and terminal ids are only unique within a daemon,
    /// so a notification must carry its host to route a tap or an action to the right one.
    public let serverID: String?
    public let pluginId: String?
    public let workspaceId: String?
    public let terminalId: String?

    public init(
        kind: Kind, agentId: String? = nil, serverID: String? = nil, pluginId: String? = nil,
        workspaceId: String? = nil, terminalId: String? = nil
    ) {
        self.kind = kind
        self.agentId = agentId
        self.serverID = serverID
        self.pluginId = pluginId
        self.workspaceId = workspaceId
        self.terminalId = terminalId
    }

    public static func agent(
        _ agentId: String, serverID: String? = nil, workspaceId: String? = nil
    ) -> AttentionTarget {
        AttentionTarget(kind: .agent, agentId: agentId, serverID: serverID, workspaceId: workspaceId)
    }

    public static func terminal(
        _ terminalId: String, serverID: String? = nil, workspaceId: String? = nil
    ) -> AttentionTarget {
        AttentionTarget(
            kind: .terminal, serverID: serverID, workspaceId: workspaceId, terminalId: terminalId)
    }

    public static func plugin(_ pluginId: String, serverID: String? = nil) -> AttentionTarget {
        AttentionTarget(kind: .plugin, serverID: serverID, pluginId: pluginId)
    }

    /// The notification `userInfo` payload. Flat strings only: `UNNotificationContent.userInfo`
    /// is `[AnyHashable: Any]`, and flat keys survive a JSON round trip unchanged.
    public var userInfo: [String: String] {
        var info = ["kind": kind.rawValue]
        if let agentId, !agentId.isEmpty { info["agentId"] = agentId }
        if let serverID, !serverID.isEmpty { info["serverID"] = serverID }
        if let pluginId, !pluginId.isEmpty { info["pluginId"] = pluginId }
        if let workspaceId, !workspaceId.isEmpty { info["workspaceId"] = workspaceId }
        if let terminalId, !terminalId.isEmpty { info["terminalId"] = terminalId }
        return info
    }

    /// Rebuilds a target from notification `userInfo`. Returns nil when the payload names no
    /// destination (a notification from another client or an older build).
    public init?(userInfo: [String: String]) {
        guard let rawKind = userInfo["kind"], let kind = Kind(rawValue: rawKind) else { return nil }
        let agentId = Self.trimmed(userInfo["agentId"])
        let serverID = Self.trimmed(userInfo["serverID"])
        let pluginId = Self.trimmed(userInfo["pluginId"])
        let workspaceId = Self.trimmed(userInfo["workspaceId"])
        let terminalId = Self.trimmed(userInfo["terminalId"])
        switch kind {
        case .agent:
            guard let agentId else { return nil }
            self.init(kind: .agent, agentId: agentId, serverID: serverID, workspaceId: workspaceId)
        case .terminal:
            guard let terminalId else { return nil }
            self.init(
                kind: .terminal, serverID: serverID, workspaceId: workspaceId,
                terminalId: terminalId)
        case .plugin:
            guard let pluginId else { return nil }
            self.init(kind: .plugin, serverID: serverID, pluginId: pluginId)
        }
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// One plugin row in Settings → Notifications: the id the mute list stores and the label to
/// show. Source: `notifications-model.ts` `NotificationPluginEntry` / `collectNotificationPlugins`.
public struct PluginNotificationEntry: Sendable, Hashable, Identifiable {
    public let id: String
    public let label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

/// UserDefaults keys shared by the settings toggles (PaseoUI) and the poster (App).
public enum AttentionNotificationKeys {
    /// On by default. The OS permission prompt is separate and happens on first use.
    public static let enabled = "paseo.notifications.enabled"

    /// One built-in event a notification can carry. The raw value is its `UserDefaults` key,
    /// mirroring upstream `notification-preferences.ts` (`agentPermission`, `agentError`,
    /// `agentFinished`, `terminalNeedsInput`, `terminalFinished`).
    public enum Event: String, CaseIterable, Sendable, Equatable {
        case agentPermission = "paseo.notifications.events.agentPermission"
        case agentError = "paseo.notifications.events.agentError"
        case agentFinished = "paseo.notifications.events.agentFinished"
        case terminalNeedsInput = "paseo.notifications.events.terminalNeedsInput"
        case terminalFinished = "paseo.notifications.events.terminalFinished"

        public var storageKey: String { rawValue }

        /// Upstream defaults: permission, error and terminal needs-input notify; finished turns
        /// stay quiet until the reader opts in.
        public var isOnByDefault: Bool {
            switch self {
            case .agentPermission, .agentError, .terminalNeedsInput: true
            case .agentFinished, .terminalFinished: false
            }
        }

        /// The stored switch, or the upstream default when the reader never touched it
        /// (malformed values normalize to the default, as upstream does).
        public func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
            defaults.object(forKey: rawValue) as? Bool ?? isOnByDefault
        }
    }

    /// SN18: the plugin half of upstream `notification-preferences.ts` — `plugins.enabled`, a
    /// per-device on/off switch, and `plugins.muted`, a sorted, trimmed, de-duplicated list of
    /// plugin IDs that stay quiet. Plugins default on; muting starts empty.
    public enum Plugin {
        public static let enabledKey = "paseo.notifications.plugins.enabled"
        public static let mutedKey = "paseo.notifications.plugins.muted"

        /// Upstream `DEFAULT_NOTIFICATION_PREFERENCES.plugins.enabled`.
        public static let isOnByDefault = true

        /// The stored switch, or the upstream default when the reader never touched it.
        public static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
            defaults.object(forKey: enabledKey) as? Bool ?? isOnByDefault
        }

        public static func setEnabled(
            _ enabled: Bool, in defaults: UserDefaults = .standard
        ) {
            defaults.set(enabled, forKey: enabledKey)
        }

        /// The muted IDs, normalized the way upstream normalizes `plugins.muted` on every write:
        /// trimmed, empty values dropped, de-duplicated and sorted. A stored array that mixes
        /// strings with other types keeps its valid IDs, matching upstream's non-string filter;
        /// `stringArray(forKey:)` would discard the whole list.
        public static func muted(in defaults: UserDefaults = .standard) -> [String] {
            let raw = defaults.array(forKey: mutedKey) ?? []
            return normalized(raw.compactMap { $0 as? String })
        }

        public static func isMuted(
            _ pluginID: String, in defaults: UserDefaults = .standard
        ) -> Bool {
            let trimmed = pluginID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            return muted(in: defaults).contains(trimmed)
        }

        /// Mutes or unmutes one plugin and keeps the stored list normalized
        /// (`setNotificationPluginMuted`). A blank ID is ignored.
        public static func setMuted(
            _ pluginID: String, _ muted: Bool, in defaults: UserDefaults = .standard
        ) {
            let trimmed = pluginID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            var ids = Set(self.muted(in: defaults))
            if muted {
                ids.insert(trimmed)
            } else {
                ids.remove(trimmed)
            }
            store(ids, in: defaults)
        }

        /// Replaces the stored mute list, normalizing it first.
        public static func setMuted(
            _ ids: Set<String>, in defaults: UserDefaults = .standard
        ) {
            store(ids, in: defaults)
        }

        /// Upstream `shouldDeliverNotification` for a plugin target: the device master switch,
        /// then the plugin switch, then the per-plugin mute. Used when a plugin notification
        /// arrives; the built-in agent and terminal events go through `Event`.
        public static func shouldDeliver(
            pluginID: String, notificationsEnabled: Bool? = nil,
            in defaults: UserDefaults = .standard
        ) -> Bool {
            let master =
                notificationsEnabled
                ?? (defaults.object(forKey: AttentionNotificationKeys.enabled) as? Bool ?? true)
            guard master, isEnabled(in: defaults) else { return false }
            return !isMuted(pluginID, in: defaults)
        }

        /// The rows Settings should show: installed plugins unioned with muted IDs (so a plugin
        /// removed after being muted still has a switch to unmute), ID ascending
        /// (`collectNotificationPlugins`). A real name wins over the bare ID, and the first real
        /// name wins over a later one.
        public static func entries(
            installed: [(id: String, name: String?)], muted: [String]
        ) -> [PluginNotificationEntry] {
            var labels: [String: String] = [:]
            func record(_ id: String, _ name: String?) {
                let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedID.isEmpty else { return }
                let trimmedName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let label = trimmedName.isEmpty ? trimmedID : trimmedName
                if let existing = labels[trimmedID], existing != trimmedID { return }
                labels[trimmedID] = label
            }
            for plugin in installed { record(plugin.id, plugin.name) }
            for mutedID in muted { record(mutedID, nil) }
            return labels.keys.sorted().map {
                PluginNotificationEntry(id: $0, label: labels[$0] ?? $0)
            }
        }

        private static func store(_ ids: Set<String>, in defaults: UserDefaults) {
            defaults.set(normalized(Array(ids)), forKey: mutedKey)
        }

        private static func normalized(_ ids: [String]) -> [String] {
            var seen: Set<String> = []
            var result: [String] = []
            for id in ids {
                let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
                result.append(trimmed)
            }
            return result.sorted()
        }
    }
}

/// One daemon-confirmed permission answer, kept on the conversation store so card taps
/// and notification actions land in the same place. Rendered only after the daemon
/// confirms (the request leaves `pendingPermissions`); until then the card owns the
/// pending state (D8).
public struct AnsweredPermission: Sendable, Hashable, Identifiable {
    public var id: String
    public var line: String

    public init(id: String, line: String) {
        self.id = id
        self.line = line
    }
}

/// One notification the app should post. Carries only plain values so the app layer never has
/// to reach back into a store to render it.
public struct AttentionIntent: Identifiable, Sendable, Equatable {
    /// Stable per destination: a newer event for the same agent/terminal replaces the older
    /// intent instead of stacking notifications.
    public let id: String
    public let target: AttentionTarget
    public let title: String
    public let body: String
    /// Wire reason (`finished`, `permission`, `needs_input`, …), for logs and diagnostics.
    public let reason: String?
    public let createdAt: Date

    public var agentId: String? { target.agentId }
    public var workspaceId: String? { target.workspaceId }
    public var terminalId: String? { target.terminalId }
    /// The plugin whose switches govern a plugin notification; nil for built-in events.
    public var pluginId: String? { target.pluginId }
}

extension AttentionIntent {
    /// The built-in switch that governs this notification, matching upstream
    /// `shouldDeliverNotification` (`notification-preferences.ts`). Nil for a reason this build
    /// does not know yet, which is delivered rather than silently dropped.
    public var notificationEvent: AttentionNotificationKeys.Event? {
        switch (target.kind, reason ?? "") {
        case (.agent, "permission"): .agentPermission
        case (.agent, "error"): .agentError
        case (.agent, "finished"): .agentFinished
        case (.terminal, "needs_input"): .terminalNeedsInput
        case (.terminal, "finished"): .terminalFinished
        default: nil
        }
    }
}

/// Turns daemon attention events into deduped notification intents. Pure Foundation +
/// Observation so it is tested on Linux; the app decides whether to post them.
///
/// Rules, matching upstream (`notifyAgentAttention` in the reference app):
/// - pure `error` attention is queued like any other event; the Agent errored switch decides
///   delivery (upstream made errors governed by preferences rather than hardcoded off);
/// - an agent the user is currently looking at is suppressed locally as well as by the daemon;
/// - the daemon's `shouldNotify` is honoured (it already elected the right client);
/// - events older than or equal to the last one seen for a destination are dropped;
/// - terminal attention uses the daemon's own title/body and its `shouldNotify`.
///
/// IMPLEMENTATION TICKET: docs/tickets/M10-notifications.md
@MainActor @Observable
public final class AttentionCenter {
    /// Intents waiting for the app to post. Oldest first; one per destination.
    public private(set) var pending: [AttentionIntent] = []
    /// The agent the user is looking at, or nil while the app is backgrounded. The shell keeps
    /// this current from the scene phase and the selected conversation.
    public private(set) var focusedAgentId: String?
    /// The daemon this centre belongs to. Set from the session's `server_info` so every intent
    /// carries the host its agent/terminal id is only unique within.
    public private(set) var serverID: String?

    /// Last attention timestamp accepted per intent id, for out-of-order and duplicate events.
    private var lastEventAt: [String: Date] = [:]

    public init() {}

    /// Updates the currently viewed agent. Pass nil when the app is not in the foreground (or
    /// no conversation is open).
    public func setFocusedAgent(_ agentId: String?) {
        focusedAgentId = agentId
    }

    /// Records the owning daemon. Called once per connected `server_info`; a reconnect to the
    /// same host keeps the id.
    internal func updateServerID(_ id: String?) {
        let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        serverID = (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    /// Handles one agent attention event. Returns the queued intent, or nil when the event was
    /// suppressed as a pure error, as another client's notification, or as the focused agent.
    @discardableResult
    public func receive(
        agentId: String, workspaceId: String?, attention: AgentAttentionDetail
    ) -> AttentionIntent? {
        let intentId = "agent:\(agentId)"
        let eventAt = attention.timestamp.flatMap(PaseoDate.parse)
        if let eventAt, let last = lastEventAt[intentId], last >= eventAt { return nil }
        if let eventAt { lastEventAt[intentId] = eventAt }

        guard attention.shouldNotify else { return nil }
        guard focusedAgentId != agentId else { return nil }

        let resolvedWorkspace =
            attention.notification?.data?.workspaceId.flatMap(Self.nonEmpty) ?? workspaceId
        let fallback = Self.agentFallback(for: attention.reason)
        let title = Self.nonEmpty(attention.notification?.title) ?? fallback.title
        let body = Self.nonEmpty(attention.notification?.body) ?? fallback.body
        let intent = AttentionIntent(
            id: intentId,
            target: .agent(agentId, serverID: serverID, workspaceId: resolvedWorkspace),
            title: title,
            body: body,
            reason: attention.reason.rawValue,
            createdAt: eventAt ?? Date()
        )
        return enqueue(intent)
    }

    /// Handles one `terminal_attention_required` message. `workspaceId` is the caller's fallback
    /// when the daemon could not resolve one (it sends `cwd` in that case).
    @discardableResult
    public func receive(
        terminal: TerminalAttentionRequired, workspaceId: String? = nil
    ) -> AttentionIntent? {
        guard terminal.shouldNotify else { return nil }
        let resolvedWorkspace = terminal.workspaceId.flatMap(Self.nonEmpty) ?? workspaceId
        let intent = AttentionIntent(
            id: "terminal:\(terminal.terminalId)",
            target: .terminal(
                terminal.terminalId, serverID: serverID, workspaceId: resolvedWorkspace),
            title: Self.nonEmpty(terminal.title) ?? "Terminal needs attention",
            body: Self.nonEmpty(terminal.body) ?? "A terminal is waiting on you.",
            reason: Self.terminalReason(terminal.reason),
            createdAt: Date()
        )
        return enqueue(intent)
    }

    /// Handles one `plugin.notification`. The per-plugin switches are applied at delivery
    /// (`AttentionNotificationKeys.Plugin.shouldDeliver`); the daemon's `shouldNotify` is
    /// honoured here first, as upstream's `deliverPluginOsNotification` does.
    @discardableResult
    public func receive(plugin notification: PluginNotification) -> AttentionIntent? {
        guard notification.shouldNotify else { return nil }
        let intent = AttentionIntent(
            id: "plugin:\(notification.pluginId):\(notification.notificationId)",
            target: .plugin(notification.pluginId, serverID: notification.serverId ?? serverID),
            title: notification.title,
            body: notification.body,
            reason: "plugin",
            createdAt: Date())
        return enqueue(intent)
    }

    /// Removes and returns every queued intent. The app drains once per change and posts them.
    @discardableResult
    public func drain() -> [AttentionIntent] {
        let intents = pending
        pending.removeAll()
        return intents
    }

    /// Drops every queued intent without returning them (notifications turned off).
    public func clear() {
        pending.removeAll()
    }

    private func enqueue(_ intent: AttentionIntent) -> AttentionIntent {
        pending.removeAll { $0.id == intent.id }
        pending.append(intent)
        return intent
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func agentFallback(for reason: AgentAttentionReason) -> (title: String, body: String) {
        switch reason {
        case .permission:
            return ("Agent needs permission", "Permission requested.")
        case .error:
            return ("Agent needs attention", "Encountered an error.")
        case .finished, .unknown:
            return ("Agent finished", "Finished working.")
        }
    }

    private static func terminalReason(_ reason: TerminalAttentionReason) -> String {
        switch reason {
        case .finished: return "finished"
        case .needsInput: return "needs_input"
        case .unknown(let value): return value
        }
    }
}
