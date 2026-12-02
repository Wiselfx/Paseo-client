import Foundation

// Host settings: the daemon's mutable config, provider enable switches, agent profiles,
// client presence heartbeats, per-device notification preferences, push-token registration and
// the slash-command menu.
//
// Source: messages.ts `MutableDaemonConfigSchema`, `MutableDaemonConfigPatchSchema`,
// `GetDaemonConfigRequestMessageSchema`, `GetDaemonConfigResponseMessageSchema`,
// `SetDaemonConfigRequestMessageSchema`, `SetDaemonConfigResponseMessageSchema`,
// `DaemonConfigChangedStatusPayloadSchema`, `ClientHeartbeatMessageSchema`,
// `RegisterPushTokenMessageSchema`, `PushUnregisterRequestSchema`,
// `PushUnregisterResponseSchema`, `ListCommandsRequestSchema`, `ListCommandsResponseSchema`,
// `AgentProfileSchema`; protocol/src/notification-preferences.ts `NotificationPreferences`.

// MARK: - Profiles

// Source: packages/protocol/src/agent-profile.ts `AgentProfileSchema`

/// A named launch bundle: provider plus the agent-config values a client would otherwise set one
/// control at a time. Field names mirror `AgentSessionConfig`.
public struct AgentProfile: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// A key into the client's icon registry, not a glyph. Unknown keys draw the default.
    public var icon: String?
    /// An identity colour name shared with host badges. Unknown values draw unthemed.
    public var color: String?
    public var provider: String
    public var model: String?
    public var modeId: String?
    public var thinkingOptionId: String?
    /// COMPAT(featureValues): added in v0.15.0, remove after 2027-05-01. Read as `options`.
    /// Older profiles store their provider switches here; the daemon folds them into `options`.
    public var featureValues: [String: JSONValue]?
    /// Provider options applied when the profile creates an agent.
    public var options: [String: JSONValue]?
    /// Creation-only system prompt applied when starting a new agent from this profile.
    public var systemPrompt: String?
    /// Free text surfaced to orchestrating agents by the `list_profiles` MCP tool.
    public var notes: String?

    public init(
        id: String, name: String, icon: String? = nil, color: String? = nil, provider: String,
        model: String? = nil, modeId: String? = nil, thinkingOptionId: String? = nil,
        featureValues: [String: JSONValue]? = nil, options: [String: JSONValue]? = nil,
        systemPrompt: String? = nil, notes: String? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.provider = provider
        self.model = model
        self.modeId = modeId
        self.thinkingOptionId = thinkingOptionId
        self.featureValues = featureValues
        self.options = options
        self.systemPrompt = systemPrompt
        self.notes = notes
    }
}

// MARK: - Daemon config

// Source: messages.ts `MutableDaemonProviderModelSchema`, `MutableDaemonProviderConfigSchema`

/// One custom model entry under `config.providers[provider].additionalModels`.
public struct DaemonProviderModel: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var label: String
    public var description: String?
    public var isDefault: Bool?

    public init(id: String, label: String, description: String? = nil, isDefault: Bool? = nil) {
        self.id = id
        self.label = label
        self.description = description
        self.isDefault = isDefault
    }
}

/// One provider's mutable daemon config. `enabled` is the provider enable switch used by the
/// host settings screen; `additionalModels` are user-added custom models; `shownModels` are the
/// model ids the user picked to list first in pickers.
public struct DaemonProviderConfig: Decodable, Sendable, Hashable {
    public var enabled: Bool?
    public var additionalModels: [DaemonProviderModel]?
    /// The provider this derived entry extends. `nil` for a plugin or a config entry that only
    /// overrides an existing provider; the remove gate uses it to tell a config-owned derived
    /// provider from a plugin, which is managed separately.
    public var extends: String?
    /// Model ids, in the order the user checked them. Empty or absent means show every model.
    public var shownModels: [String]?
    /// Provider-specific Paseo tool policy; kept raw because its shape is provider-owned.
    public var paseoTools: JSONValue?

    private enum K: String, CodingKey {
        case enabled, additionalModels, extends, shownModels, paseoTools
    }

    public init(
        enabled: Bool? = nil, additionalModels: [DaemonProviderModel]? = nil,
        extends: String? = nil, shownModels: [String]? = nil, paseoTools: JSONValue? = nil
    ) {
        self.enabled = enabled
        self.additionalModels = additionalModels
        self.extends = extends
        self.shownModels = shownModels
        self.paseoTools = paseoTools
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
        additionalModels = try? c.decodeIfPresent([DaemonProviderModel].self, forKey: .additionalModels)
        extends = try? c.decodeIfPresent(String.self, forKey: .extends)
        shownModels = try? c.decodeIfPresent([String].self, forKey: .shownModels)
        paseoTools = try? c.decodeIfPresent(JSONValue.self, forKey: .paseoTools)
    }
}

// Source: messages.ts `MutableDaemonConfigSchema`

/// The daemon's read model for host settings. Unknown top-level keys are ignored; every nested
/// value is decoded leniently so a newer daemon cannot make the whole config unreadable.
public struct DaemonConfig: Decodable, Sendable, Hashable {
    public struct MCP: Decodable, Sendable, Hashable {
        public var enabled: Bool?
        public var injectIntoAgents: Bool?
    }

    public struct Relay: Decodable, Sendable, Hashable {
        public var enabled: Bool
        public var requireProtectedSecurity: Bool?
    }

    public struct Usage: Decodable, Sendable, Hashable {
        public var enabled: Bool
    }

    public struct BrowserTools: Decodable, Sendable, Hashable {
        public var enabled: Bool
    }

    /// `MutableDaemonToolsConfigSchema` (`daemon.tools`, daemon v0.18.2). Optional while older
    /// daemons omit it; the legacy `mcp.injectIntoAgents` and `browserTools.enabled` still apply.
    public struct Tools: Decodable, Sendable, Hashable {
        /// Per-group switches. Unknown groups are ignored, so a newer daemon stays readable.
        public struct Groups: Decodable, Sendable, Hashable {
            public var orchestration: Bool?
            public var schedules: Bool?
            public var changeRequests: Bool?
            public var browser: Bool?
        }

        public var enabled: Bool?
        public var groups: Groups?
    }

    public struct StructuredGenerationProvider: Codable, Sendable, Hashable {
        public var provider: String
        public var model: String?
        public var thinkingOptionId: String?

        public init(provider: String, model: String? = nil, thinkingOptionId: String? = nil) {
            self.provider = provider
            self.model = model
            self.thinkingOptionId = thinkingOptionId
        }
    }

    public struct MetadataGeneration: Codable, Sendable, Hashable {
        public var providers: [StructuredGenerationProvider]
        /// Host-wide instructions added to titles, branch names, commit messages and pull
        /// request drafts. COMPAT(metadataGenerationInstructions): added in v0.18.0, older
        /// daemons omit it. The daemon trims it and drops the key when it is blank.
        public var instructions: String?

        public init(
            providers: [StructuredGenerationProvider] = [], instructions: String? = nil
        ) {
            self.providers = providers
            self.instructions = instructions
        }
    }

    public var relay: Relay?
    public var mcp: MCP?
    public var tools: Tools?
    public var usage: Usage?
    public var browserTools: BrowserTools?
    public var providers: [String: DaemonProviderConfig]
    public var metadataGeneration: MetadataGeneration?
    public var autoArchiveAfterMerge: Bool
    public var enableTerminalAgentHooks: Bool
    public var idleRuntimeCleanup: Bool?
    public var resumeOnStartup: Bool?
    public var resumePrompt: String?
    public var appendSystemPrompt: String
    public var terminalProfiles: [TerminalProfile]?
    public var agentProfiles: [AgentProfile]?
    /// The host-wide plugin switch. Plugins are off unless the user turns them on; only the
    /// Plugins settings page writes it (`globalTitle`/`globalHint` upstream).
    public var pluginsEnabled: Bool?
    /// Read-only through `set_daemon_config_request`, but useful for diagnostics.
    public var hostnames: JSONValue?
    public var cors: JSONValue?
    public var trustedProxies: JSONValue?
    public var git: JSONValue?
    public var app: JSONValue?
    /// Speech settings and other feature-specific config; shape is owned by the daemon.
    public var features: JSONValue?
    public var skills: JSONValue?
    public var plugins: JSONValue?
    public var envOverrides: [String: String]?

    private enum K: String, CodingKey {
        case relay, mcp, tools, usage, browserTools, providers, metadataGeneration
        case autoArchiveAfterMerge, enableTerminalAgentHooks, idleRuntimeCleanup
        case resumeOnStartup, resumePrompt, appendSystemPrompt, terminalProfiles
        case agentProfiles, pluginsEnabled
        case hostnames, cors, trustedProxies, git, app, features, skills, plugins, envOverrides
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        relay = try? c.decodeIfPresent(Relay.self, forKey: .relay)
        mcp = try? c.decodeIfPresent(MCP.self, forKey: .mcp)
        tools = try? c.decodeIfPresent(Tools.self, forKey: .tools)
        usage = try? c.decodeIfPresent(Usage.self, forKey: .usage)
        browserTools = try? c.decodeIfPresent(BrowserTools.self, forKey: .browserTools)
        providers = (try? c.decodeIfPresent([String: DaemonProviderConfig].self, forKey: .providers)) ?? [:]
        metadataGeneration = try? c.decodeIfPresent(MetadataGeneration.self, forKey: .metadataGeneration)
        autoArchiveAfterMerge = try c.decodeIfPresent(Bool.self, forKey: .autoArchiveAfterMerge) ?? false
        enableTerminalAgentHooks = try c.decodeIfPresent(Bool.self, forKey: .enableTerminalAgentHooks) ?? false
        idleRuntimeCleanup = try? c.decodeIfPresent(Bool.self, forKey: .idleRuntimeCleanup)
        resumeOnStartup = try? c.decodeIfPresent(Bool.self, forKey: .resumeOnStartup)
        resumePrompt = try? c.decodeIfPresent(String.self, forKey: .resumePrompt)
        appendSystemPrompt = try c.decodeIfPresent(String.self, forKey: .appendSystemPrompt) ?? ""
        terminalProfiles = try? c.decodeIfPresent([TerminalProfile].self, forKey: .terminalProfiles)
        agentProfiles = try? c.decodeIfPresent([AgentProfile].self, forKey: .agentProfiles)
        pluginsEnabled = try? c.decodeIfPresent(Bool.self, forKey: .pluginsEnabled)
        hostnames = try? c.decodeIfPresent(JSONValue.self, forKey: .hostnames)
        cors = try? c.decodeIfPresent(JSONValue.self, forKey: .cors)
        trustedProxies = try? c.decodeIfPresent(JSONValue.self, forKey: .trustedProxies)
        git = try? c.decodeIfPresent(JSONValue.self, forKey: .git)
        app = try? c.decodeIfPresent(JSONValue.self, forKey: .app)
        features = try? c.decodeIfPresent(JSONValue.self, forKey: .features)
        skills = try? c.decodeIfPresent(JSONValue.self, forKey: .skills)
        plugins = try? c.decodeIfPresent(JSONValue.self, forKey: .plugins)
        envOverrides = try? c.decodeIfPresent([String: String].self, forKey: .envOverrides)
    }
}

// Source: messages.ts `MutableDaemonConfigPatchSchema`

/// The patchable subset this client writes. Fields left nil stay out of the frame; `providers`
/// is a per-provider merge (`removeProviders` deletes entries). The daemon's patch schema is
/// narrower than its read model: hostnames, cors, trustedProxies, git, app, skills and
/// envOverrides are read-only through this RPC.
public struct DaemonConfigPatch: Encodable, Sendable, Equatable {
    public struct Relay: Encodable, Sendable, Equatable {
        public var enabled: Bool?
        public var requireProtectedSecurity: Bool?

        public init(enabled: Bool? = nil, requireProtectedSecurity: Bool? = nil) {
            self.enabled = enabled
            self.requireProtectedSecurity = requireProtectedSecurity
        }
    }

    public struct MCP: Encodable, Sendable, Equatable {
        public var injectIntoAgents: Bool?

        public init(injectIntoAgents: Bool? = nil) {
            self.injectIntoAgents = injectIntoAgents
        }
    }

    public struct Usage: Encodable, Sendable, Equatable {
        public var enabled: Bool?

        public init(enabled: Bool? = nil) {
            self.enabled = enabled
        }
    }

    public struct BrowserTools: Encodable, Sendable, Equatable {
        public var enabled: Bool?

        public init(enabled: Bool? = nil) {
            self.enabled = enabled
        }
    }

    /// `MutableDaemonToolsConfigPatchSchema` (`daemon.tools`). Nil fields stay out of the frame,
    /// so the master switch never rewrites the host's groups and a group switch never rewrites
    /// the master.
    public struct Tools: Encodable, Sendable, Equatable {
        public struct Groups: Encodable, Sendable, Equatable {
            public var orchestration: Bool?
            public var schedules: Bool?
            public var changeRequests: Bool?
            public var browser: Bool?

            public init(
                orchestration: Bool? = nil, schedules: Bool? = nil,
                changeRequests: Bool? = nil, browser: Bool? = nil
            ) {
                self.orchestration = orchestration
                self.schedules = schedules
                self.changeRequests = changeRequests
                self.browser = browser
            }
        }

        public var enabled: Bool?
        public var groups: Groups?

        public init(enabled: Bool? = nil, groups: Groups? = nil) {
            self.enabled = enabled
            self.groups = groups
        }
    }

    public struct Provider: Encodable, Sendable, Equatable {
        public var enabled: Bool?
        public var additionalModels: [DaemonProviderModel]?
        public var shownModels: [String]?
        public var paseoTools: JSONValue?
        /// A catalogue provider is written as an ACP definition: `extends` selects the adapter,
        /// and `label`, `description`, `command`, `env` and `params` configure it. The daemon's
        /// patch schema passes these through (`MutableDaemonProviderConfigSchema.passthrough`).
        public var extends: String?
        public var label: String?
        /// The provider's summary, as shown by the catalogue and the provider page.
        public var description: String?
        public var command: [String]?
        public var env: [String: String]?
        /// Provider-owned options; kept raw because its shape is the provider's.
        public var params: JSONValue?

        public init(
            enabled: Bool? = nil, additionalModels: [DaemonProviderModel]? = nil,
            shownModels: [String]? = nil, paseoTools: JSONValue? = nil,
            extends: String? = nil, label: String? = nil,
            description: String? = nil, command: [String]? = nil,
            env: [String: String]? = nil, params: JSONValue? = nil
        ) {
            self.enabled = enabled
            self.additionalModels = additionalModels
            self.shownModels = shownModels
            self.paseoTools = paseoTools
            self.extends = extends
            self.label = label
            self.description = description
            self.command = command
            self.env = env
            self.params = params
        }
    }

    public struct MetadataGeneration: Encodable, Sendable, Equatable {
        public var providers: [DaemonConfig.StructuredGenerationProvider]?
        /// The daemon's patch schema keeps this separate from `providers`: nil leaves the saved
        /// providers untouched, so setting instructions never wipes the configured model.
        /// An empty string is sent and clears the saved instructions.
        public var instructions: String?

        public init(
            providers: [DaemonConfig.StructuredGenerationProvider]? = nil, instructions: String? = nil
        ) {
            self.providers = providers
            self.instructions = instructions
        }
    }

    public var relay: Relay?
    public var mcp: MCP?
    public var tools: Tools?
    public var usage: Usage?
    public var browserTools: BrowserTools?
    public var providers: [String: Provider]?
    public var removeProviders: [String]?
    public var metadataGeneration: MetadataGeneration?
    public var autoArchiveAfterMerge: Bool?
    public var enableTerminalAgentHooks: Bool?
    public var idleRuntimeCleanup: Bool?
    public var resumeOnStartup: Bool?
    public var resumePrompt: String?
    public var appendSystemPrompt: String?
    public var terminalProfiles: [TerminalProfile]?
    public var agentProfiles: [AgentProfile]?
    /// The host-wide plugin switch. Plugins are off unless the user turns them on; a nil patch
    /// field leaves the saved value alone, so other config writes never flip plugins.
    public var pluginsEnabled: Bool?
    /// Speech settings (`config.features`), as a deep-partial JSON object. The Voice page
    /// only ever sets the speech subtree; keys the daemon owns are untouched.
    public var features: JSONValue?

    public init() {}
}

// Source: messages.ts `GetDaemonConfigRequestMessageSchema`,
// `GetDaemonConfigResponseMessageSchema`

public struct GetDaemonConfigRequest: PaseoRequest {
    public static let type = "get_daemon_config_request"
    public static let responseType = "get_daemon_config_response"
    public var requestId = ""
    public init() {}

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var config: DaemonConfig
    }
}

// Source: messages.ts `SetDaemonConfigRequestMessageSchema`,
// `SetDaemonConfigResponseMessageSchema`

public struct SetDaemonConfigRequest: PaseoRequest {
    public static let type = "set_daemon_config_request"
    public static let responseType = "set_daemon_config_response"
    public var requestId = ""
    public var config: DaemonConfigPatch
    public init(config: DaemonConfigPatch) { self.config = config }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var config: DaemonConfig
    }
}

// Source: messages.ts `DaemonConfigChangedStatusPayloadSchema`

/// `status` with `payload.status == "daemon_config_changed"`, carrying the full effective config.
public struct DaemonConfigChanged: Decodable, Sendable {
    public var status: String
    public var config: DaemonConfig
}

// Source: messages.ts `DaemonConfigReloadRequestSchema` (:1538),
// `DaemonConfigReloadResponseSchema` (:5552-5561)

/// Re-reads `config.json` and reports what the running daemon applied. Gated by
/// `features.daemonConfigReload` (`messages.ts:3956`). Upstream: `public-docs/configuration.md:59`
/// ("Output distinguishes applied changes, restart requirements, and deployment overrides").
public struct ReloadDaemonConfigRequest: PaseoRequest {
    public static let type = "daemon.config.reload.request"
    public static let responseType = "daemon.config.reload.response"
    public var requestId = ""
    public init() {}

    public struct Response: Decodable, Sendable {
        public var requestId: String
        /// Changed settings the running daemon picked up.
        public var appliedPaths: [String]
        /// Changed settings the running daemon cannot pick up; they need a restart.
        public var restartRequiredPaths: [String]
        /// Settings a deployment override keeps from taking effect.
        public var overrideControlledPaths: [String]
    }
}

// Source: messages.ts `RestartServerRequestMessageSchema` (:2005-2011),
// `RestartRequestedStatusPayloadSchema` (:4199-4204)

/// Restarts the daemon process. Running agents keep going; the socket drops and the client
/// reconnects on its own. Answered on the `status` stream with `restart_requested`, correlated by
/// `requestId`. Upstream: `public-docs/troubleshooting.md` ("Restart daemon").
public struct RestartServerRequest: PaseoRequest {
    public static let type = "restart_server_request"
    public static let responseType = "status"
    public var requestId = ""
    public var reason: String?
    /// Restart keeps terminals unless this is true. Only sent when asked for; daemons without
    /// `features.terminalsSurviveRestart` ignore it and close terminals anyway.
    public var killTerminals: Bool?

    public init(reason: String? = nil, killTerminals: Bool? = nil) {
        self.reason = reason
        self.killTerminals = (killTerminals == true) ? true : nil
    }

    public struct Response: Decodable, Sendable {
        public var status: String
        public var requestId: String
        public var clientId: String?
        public var reason: String?
    }
}

// MARK: - Presence

// Source: messages.ts `ClientHeartbeatMessageSchema`

public enum PresenceDeviceType: String, Sendable, Equatable {
    case web
    case mobile
}

/// Fire-and-forget presence. The daemon uses it to decide whether attention becomes push,
/// in-app notification, or nothing at all. There is no response.
public struct ClientHeartbeat: PaseoOutboundMessage {
    public static let type = "client_heartbeat"
    public var deviceType: PresenceDeviceType
    /// The agent the user is looking at, if any. Encoded as `null` when absent.
    public var focusedAgentId: String?
    /// COMPAT `terminalFocusHeartbeat`; encoded as `null` when absent.
    public var focusedTerminalId: String?
    public var lastActivityAt: String
    public var appVisible: Bool
    public var appVisibilityChangedAt: String?

    public init(
        deviceType: PresenceDeviceType = .mobile, focusedAgentId: String? = nil,
        focusedTerminalId: String? = nil, lastActivityAt: String, appVisible: Bool,
        appVisibilityChangedAt: String? = nil
    ) {
        self.deviceType = deviceType
        self.focusedAgentId = focusedAgentId
        self.focusedTerminalId = focusedTerminalId
        self.lastActivityAt = lastActivityAt
        self.appVisible = appVisible
        self.appVisibilityChangedAt = appVisibilityChangedAt
    }

    private enum K: String, CodingKey {
        case deviceType, focusedAgentId, focusedTerminalId, lastActivityAt, appVisible
        case appVisibilityChangedAt
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(deviceType.rawValue, forKey: .deviceType)
        // The schema requires the nullable keys to be present; the daemon treats null as absent.
        if let focusedAgentId {
            try c.encode(focusedAgentId, forKey: .focusedAgentId)
        } else {
            try c.encodeNil(forKey: .focusedAgentId)
        }
        if let focusedTerminalId {
            try c.encode(focusedTerminalId, forKey: .focusedTerminalId)
        } else {
            try c.encodeNil(forKey: .focusedTerminalId)
        }
        try c.encode(lastActivityAt, forKey: .lastActivityAt)
        try c.encode(appVisible, forKey: .appVisible)
        if let appVisibilityChangedAt {
            try c.encode(appVisibilityChangedAt, forKey: .appVisibilityChangedAt)
        }
    }
}

// MARK: - Notification preferences

// Source: protocol/src/notification-preferences.ts `NotificationPreferences`,
// `DEFAULT_NOTIFICATION_PREFERENCES`, `normalizeNotificationPreferences` and
// `shouldDeliverNotification`.

/// Per-device notification preferences. The app persists them locally and sends them with the
/// push token; the daemon decides push delivery from its stored copy. Every field has an upstream
/// default, and decoding mirrors `normalizeNotificationPreferences`: a missing or malformed field
/// falls back to its default instead of failing the whole object.
public struct NotificationPreferences: Codable, Sendable, Hashable {
    public struct Events: Codable, Sendable, Hashable {
        /// `events.agentPermission`; default true.
        public var agentPermission: Bool
        /// `events.agentError`; default true (error pushes are eligible upstream).
        public var agentError: Bool
        /// `events.agentFinished`; default false, so a finished turn does not push.
        public var agentFinished: Bool
        /// `events.terminalNeedsInput`; default true.
        public var terminalNeedsInput: Bool
        /// `events.terminalFinished`; default false.
        public var terminalFinished: Bool

        public init(
            agentPermission: Bool = true, agentError: Bool = true, agentFinished: Bool = false,
            terminalNeedsInput: Bool = true, terminalFinished: Bool = false
        ) {
            self.agentPermission = agentPermission
            self.agentError = agentError
            self.agentFinished = agentFinished
            self.terminalNeedsInput = terminalNeedsInput
            self.terminalFinished = terminalFinished
        }

        private enum CodingKeys: String, CodingKey {
            case agentPermission, agentError, agentFinished, terminalNeedsInput, terminalFinished
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Events()
            self.init(
                agentPermission: (try? c.decodeIfPresent(Bool.self, forKey: .agentPermission))
                    ?? d.agentPermission,
                agentError: (try? c.decodeIfPresent(Bool.self, forKey: .agentError))
                    ?? d.agentError,
                agentFinished: (try? c.decodeIfPresent(Bool.self, forKey: .agentFinished))
                    ?? d.agentFinished,
                terminalNeedsInput: (try? c.decodeIfPresent(Bool.self, forKey: .terminalNeedsInput))
                    ?? d.terminalNeedsInput,
                terminalFinished: (try? c.decodeIfPresent(Bool.self, forKey: .terminalFinished))
                    ?? d.terminalFinished
            )
        }
    }

    public struct Plugins: Codable, Sendable, Hashable {
        /// `plugins.enabled`; default true.
        public var enabled: Bool
        /// Plugin ids muted on this device. Kept trimmed, non-empty, unique and sorted.
        public var muted: [String]

        public init(enabled: Bool = true, muted: [String] = []) {
            self.enabled = enabled
            self.muted = Self.normalized(muted)
        }

        private enum CodingKeys: String, CodingKey { case enabled, muted }

        /// Trims, drops empties, de-duplicates and sorts, matching `normalizeNotificationPreferences`.
        public static func normalized(_ ids: [String]) -> [String] {
            let trimmed = ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return Array(Set(trimmed)).sorted()
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // Upstream keeps only string ids from `muted`, dropping any other JSON value.
            let rawMuted = (try? c.decodeIfPresent([JSONValue].self, forKey: .muted)) ?? []
            let muted = rawMuted.compactMap { value -> String? in
                guard case .string(let id) = value else { return nil }
                return id
            }
            self.init(
                enabled: (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true,
                muted: muted
            )
        }
    }

    /// Master switch (`preferences.enabled`); default true.
    public var enabled: Bool
    public var events: Events
    public var plugins: Plugins

    public init(enabled: Bool = true, events: Events = Events(), plugins: Plugins = Plugins()) {
        self.enabled = enabled
        self.events = events
        self.plugins = plugins
    }

    /// Upstream `DEFAULT_NOTIFICATION_PREFERENCES`.
    public static let `default` = NotificationPreferences()

    private enum CodingKeys: String, CodingKey { case enabled, events, plugins }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationPreferences.default
        self.init(
            enabled: (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled,
            events: (try? c.decodeIfPresent(Events.self, forKey: .events)) ?? d.events,
            plugins: (try? c.decodeIfPresent(Plugins.self, forKey: .plugins)) ?? d.plugins
        )
    }

    /// Upstream `shouldDeliverNotification`. The master switch stops everything; otherwise the
    /// matching event switch decides, and plugins add their own enabled switch plus a mute list.
    public func shouldDeliver(_ target: NotificationDeliveryKind) -> Bool {
        guard enabled else { return false }
        switch target {
        case .agent(let reason):
            switch reason {
            case .permission: return events.agentPermission
            case .error: return events.agentError
            case .finished: return events.agentFinished
            }
        case .terminal(let reason):
            switch reason {
            case .needsInput: return events.terminalNeedsInput
            case .finished: return events.terminalFinished
            }
        case .plugin(let pluginId):
            guard plugins.enabled else { return false }
            return !plugins.muted.contains(pluginId)
        }
    }
}

/// What an attention or push event is about, mirroring upstream `NotificationKind`.
public enum NotificationDeliveryKind: Sendable, Hashable {
    public enum AgentReason: String, Sendable, Hashable { case permission, error, finished }
    public enum TerminalReason: String, Sendable, Hashable {
        case needsInput = "needs_input"
        case finished
    }

    case agent(AgentReason)
    case terminal(TerminalReason)
    case plugin(pluginId: String)
}

// MARK: - Push registration

// Source: messages.ts `RegisterPushTokenMessageSchema`

/// Registers an Expo push token for this app install. Fire-and-forget; the daemon renews its
/// lease on each heartbeat.
public struct RegisterPushToken: PaseoOutboundMessage {
    public static let type = "register_push_token"
    public var token: String
    /// Per-device delivery preferences. The daemon stores them with the token lease and uses them
    /// to decide push delivery. Omitted for daemons without `features.pushNotificationPreferences`.
    public var preferences: NotificationPreferences?
    public init(token: String, preferences: NotificationPreferences? = nil) {
        self.token = token
        self.preferences = preferences
    }
}

// Source: messages.ts `PushUnregisterRequestSchema`, `PushUnregisterResponseSchema`

/// Revokes a push token. Gated for the sender on `features.pushTokenRevocation`.
public struct PushUnregisterRequest: PaseoRequest {
    public static let type = "push.unregister.request"
    public static let responseType = "push.unregister.response"
    public var requestId = ""
    public var token: String
    public init(token: String) { self.token = token }

    public struct Response: Decodable, Sendable {
        public var requestId: String
    }
}

// MARK: - Slash commands

// Source: messages.ts `ListCommandsDraftConfigSchema`

/// The draft config for listing commands before an agent exists. A draft needs an explicit model;
/// the daemon never resolves a default model for catalogue discovery.
public struct AgentDraftConfig: Encodable, Sendable, Hashable {
    public var provider: String
    public var cwd: String
    public var modeId: String?
    public var model: String?
    public var thinkingOptionId: String?
    /// COMPAT(featureValues): older clients send the provider switches here; the daemon folds
    /// them into `providerOptions`.
    public var featureValues: [String: JSONValue]?
    /// The provider's option values for this draft, including a profile's saved features.
    public var providerOptions: [String: JSONValue]?

    public init(
        provider: String, cwd: String, modeId: String? = nil, model: String? = nil,
        thinkingOptionId: String? = nil, featureValues: [String: JSONValue]? = nil,
        providerOptions: [String: JSONValue]? = nil
    ) {
        self.provider = provider
        self.cwd = cwd
        self.modeId = modeId
        self.model = model
        self.thinkingOptionId = thinkingOptionId
        self.featureValues = featureValues
        self.providerOptions = providerOptions
    }
}

// Source: messages.ts `AgentSlashCommandSchema`

/// One provider-native or Paseo-injected slash command. `kind` is provider-defined; unknown values
/// stay usable rather than failing the whole response.
public enum AgentCommandKind: Sendable, Hashable {
    case command
    case skill
    case unknown(String)

    public init(wire: String?) {
        switch wire {
        case "command": self = .command
        case "skill": self = .skill
        case let other?: self = .unknown(other)
        case nil: self = .command
        }
    }
}

public struct AgentSlashCommand: Decodable, Sendable, Hashable, Identifiable {
    public var name: String
    public var description: String
    public var argumentHint: String
    public var kind: AgentCommandKind

    public nonisolated var id: String { name }

    private enum K: String, CodingKey { case name, description, argumentHint, kind }

    public init(name: String, description: String = "", argumentHint: String = "", kind: AgentCommandKind = .command) {
        self.name = name
        self.description = description
        self.argumentHint = argumentHint
        self.kind = kind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        argumentHint = try c.decodeIfPresent(String.self, forKey: .argumentHint) ?? ""
        kind = AgentCommandKind(wire: try c.decodeIfPresent(String.self, forKey: .kind))
    }
}

// Source: messages.ts `ListCommandsRequestSchema`, `ListCommandsResponseSchema`

/// Lists slash commands for a live agent, or for a draft when `draftConfig` is present.
public struct ListCommandsRequest: PaseoRequest {
    public static let type = "list_commands_request"
    public static let responseType = "list_commands_response"
    public var requestId = ""
    public var agentId: String
    public var draftConfig: AgentDraftConfig?

    public init(agentId: String, draftConfig: AgentDraftConfig? = nil) {
        self.agentId = agentId
        self.draftConfig = draftConfig
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var agentId: String
        public var commands: [AgentSlashCommand]
        public var error: String?

        private enum K: String, CodingKey { case requestId, agentId, commands, error }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
            // Present in the source schema, but tolerate an older/partial daemon.
            agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? ""
            commands = (try? c.decodeIfPresent([AgentSlashCommand].self, forKey: .commands)) ?? []
            error = try? c.decodeIfPresent(String.self, forKey: .error)
        }
    }
}
