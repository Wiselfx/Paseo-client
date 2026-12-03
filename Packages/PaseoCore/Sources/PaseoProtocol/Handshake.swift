import Foundation

// Source: messages.ts `WSHelloMessageSchema`, `WSHelloRejectedMessageSchema`, `server_info` status.

/// Wire protocol version this client speaks. The daemon negotiates down to min(client, daemon).
public let paseoProtocolVersion = 1

public enum Credential: Sendable, Hashable {
    /// Daemon password (`paseo daemon set-password`). What the phone uses over LAN/Tailscale.
    case password(String)
    /// `$PASEO_HOME/local-credential`. Only for tools running on the daemon's own machine.
    case localCredential(String)
}

/// Client capability names this client advertises. Only advertise behavior this client implements.
/// Source: packages/protocol/src/client-capabilities.ts `CLIENT_CAPS`.
public enum ClientCapabilities {
    public static let helloRejection = "hello_rejection"
    public static let terminalChunkedReplay = "terminal_chunked_replay"
    /// The daemon honors `agent.provider_subagents.list.request` and pushes update events only
    /// to clients advertising this capability. The wire name is snake_case, like every other
    /// entry in `CLIENT_CAPS` (`packages/protocol/src/client-capabilities.ts`: `providerSubagents:
    /// "provider_subagents"`); a camelCase key is silently ignored by the daemon, so the
    /// subagent list never refreshed and the chat pill never appeared.
    public static let providerSubagents = "provider_subagents"
    /// The daemon renders a provider subagent's timeline as ordinary projected rows and sends
    /// `hasOlder`/`hasNewer` only to clients advertising this capability. Without it the daemon
    /// answers every `agent.provider_subagents.timeline.get.request` with a single canned row,
    /// "Please upgrade the Paseo app to view this subagent conversation."
    /// (`server/src/server/session.ts:8583-8615`, `CLIENT_CAPS.projectedSubagentTimeline`).
    public static let projectedSubagentTimeline = "projected_subagent_timeline"
    /// The daemon sends `provider_switch` timeline items only to clients advertising this
    /// capability (`CLIENT_CAPS.timelineProviderSwitches`, daemon v0.18.0). Advertised in the same
    /// change that renders the marker; `timeline_rewind_operations` is deliberately NOT advertised
    /// (rewind operations are deferred).
    public static let timelineProviderSwitches = "timeline_provider_switches"
    // L3 Part A: capability audit. Upstream: packages/protocol/src/client-capabilities.ts (`CLIENT_CAPS`,
    // 23 names; the ledger's 22 missed `binary_chunking_v1` because its grep pattern has no digits) plus
    // `voice` in the hello schema (packages/protocol/src/messages.ts:8118).
    // Each row: daemon effect (server/src/server/session.ts unless noted) -> our decoder -> decision.
    //   ADV = advertised below.  OK = verified safe, NOT advertised yet (see BLOCKED).
    //   NO  = not advertised: our client would mis-handle what the daemon then sends.
    //   terminal_chunked_replay  ADV  replayBegin/Data/End opcodes 0x06-0x08 decoded (Terminals.swift:467-474).
    //   hello_rejection          ADV  daemon sends hello.rejected (websocket-server.ts:1925); HelloRejected.
    //   owned_subscriptions      ADV  (OwnedSubscriptions.isEnabled) delivery.attach (session.ts:1372).
    //   provider_subagents       ADV  (already advertised; session.ts:2096).
    //   projected_subagent_timeline ADV (already advertised; session.ts:2044).
    //   workspace_setup_observation ADV (conditional on owned_subscriptions; session.ts:2545).
    //   voice                    ADV  (VoiceMode.isEnabled; messages.ts:8118, not in CLIENT_CAPS).
    //   binary_chunking_v1       NO   daemon chunks every outbound binary frame (websocket-server.ts:1305);
    //                                 no chunk reassembly exists in PaseoKit.
    //   terminal_reflowable_snapshot NO  daemon adds gridWrapped/scrollbackWrapped; we do not reflow (ticket).
    //   compact_provider_snapshots NO  daemon sends `entries: []` + snapshotHash (provider-catalog-session.ts,
    //                                 `identified`); our snapshot decoder reads entries only -> empty catalog.
    //   provider_snapshot_references NO only read inside the compact branch; meaningless without it.
    //   plugin_timeline_items    NO   daemon stops filtering `plugin` rows (session.ts:1485). They decode to
    //                                 `.unknown` (Timeline.swift:119) and release renders nothing (D-020):
    //                                 advertising now would leave silent holes. Advertise after D-020.
    //   plugin_binary_payloads   NO   daemon sends plugin RPC output as binary 0x21, no JSON follows
    //                                 (binary-frames/plugin.ts:11, session.ts:2832); no consumer here.
    //   background_agents        NO   inclusive reads from a source without it resolve to "workspaces"
    //                                 (session.ts `resolveBackgroundVisibility`: true only with the cap), so
    //                                 agent-level background agents are not sent today. With it the daemon
    //                                 sends them too (agent.background, v0.15.0). AgentSnapshot decodes
    //                                 `background` and the All-hosts fleet filters it defensively, but the
    //                                 single-host directory/tabs still render those rows as ordinary agents,
    //                                 so advertising would surface them. Advertise once that filter exists.
    //   browser_host             NO   needs a browser automation host we do not run.
    //   BLOCKED (verified OK, but advertising them changes the pinned set asserted by
    //   OwnedSubscriptionsCapabilityTests:14-27, which this ticket may not edit):
    //   explicit_event_subscriptions  legacyWantsEvent gates non-modern sources only (session.ts:9168, 9461).
    //   all_providers            daemon gate already open: appVersion floor 0.1.45 (session.ts:321, 2316);
    //                                 provider ids are open Strings (Agents.swift:31).
    //   selective_agent_timeline modern path already applies it (session.ts:1516-1529).
    //   reasoning_merge_enum     daemon keeps `reasoning_merge` in `collapsed` (session.ts:8450); no decoder
    //                                 reads `collapsed` here or upstream (messages.ts:5034).
    //   custom_mode_icons        daemon downgrades icons to ShieldCheck without it (provider-catalog-session.ts);
    //                                 AgentMode.icon is an open String (Agents.swift:21-26), nothing renders it.
    //   project_updates          legacy gate only (session.ts:9465); ProjectUpdate decodes upsert/remove/unknown
    //                                 (Workspaces.swift:300).
    //   timeline_replacement_invalidation  DaemonConnection.swift:600 decodes agent.timeline.replacement and
    //                                 HostSession.swift:376 reloads; the ledger's "0 hits" is stale.
    //   timeline_notifications   daemon filter (session.ts:1484); notification decodes (Timeline.swift:17,108)
    //                                 and renders (ClaudeToolDetail.swift:383).
    //   workspace_setup_blocked  daemon sends blockedSource (session.ts:9280); decodes
    //                                 (WorkspaceSetup.swift:87, 155).
    /// Every behavior this client actually implements. No `binary_chunking_v1` sends (we never
    /// chunk). `owned_subscriptions` and its `workspace_setup_observation` companion are
    /// advertised only while `OwnedSubscriptions.isEnabled`; every subscription path in the
    /// stores implements the modern protocol (see `docs/research/09-owned-subscriptions.md`).
    /// `voice` is advertised only while `VoiceMode.isEnabled` (realtime voice mode,
    /// `VoiceModeSession`).
    public static let implemented: [String: Bool] = {
        var capabilities: [String: Bool] = [
            helloRejection: true,
            terminalChunkedReplay: true,
            providerSubagents: true,
            projectedSubagentTimeline: true,
            "timeline_replacement_invalidation": true,
            "timeline_notifications": true,
            // Renders `provider_switch` markers (ProviderSwitchMarker) and sends
            // `agent.provider.switch.request`; daemon v0.18.0 gates both on features.providerSwitching.
            timelineProviderSwitches: true,
            "workspace_setup_blocked": true,
        ]
        if OwnedSubscriptions.isEnabled {
            capabilities[OwnedSubscriptions.capability] = true
            capabilities[OwnedSubscriptions.setupObservationCapability] = true
        }
        if VoiceMode.isEnabled {
            capabilities[VoiceMode.capability] = true
        }
        return capabilities
    }()
}

/// Oldest app version the daemon treats as provider-aware. Before it (see `MIN_VERSION_ALL_PROVIDERS`
/// in `packages/server/src/server/session.ts`) the daemon hides every provider outside the legacy
/// `claude`/`codex`/`opencode` set, because those clients validate provider ids against a closed
/// enum and reject a whole session message that names `pi`, `omp`, etc. This client decodes
/// provider ids as strings, so it can honestly advertise this floor. Source: `messages.ts`
/// `WSHelloMessageSchema` and `docs/providers.md`.
public let paseoProviderAwareAppVersion = "0.1.45"

/// First frame after the socket opens. Not session-wrapped.
public struct Hello: Encodable, Sendable {
    public var type = "hello"
    public var clientId: String
    public var clientType = "mobile"
    public var protocolVersion = paseoProtocolVersion
    public var appVersion: String?
    /// What this device calls itself. `platform: "ios"`; older daemons ignore the key
    /// (`WSHelloMessageSchema.clientInfo`, daemon v0.19.0).
    public var clientInfo: HelloClientInfo?
    public var auth: Auth?
    /// Client capability flags. Only advertise behavior this client implements.
    public var capabilities: [String: Bool]

    public struct Auth: Encodable, Sendable {
        public var kind: String
        public var password: String?
        public var token: String?
    }

    /// - Parameter clientName: the device name shown in another client's connected-clients card
    ///   (upstream sends `Constants.deviceName` as `clientInfo.name`).
    public init(
        clientId: String, appVersion: String?, credential: Credential?,
        clientInfo: HelloClientInfo? = nil, clientName: String? = nil,
        capabilities: [String: Bool] = ClientCapabilities.implemented
    ) {
        self.clientId = clientId
        self.appVersion = Self.wireAppVersion(appVersion)
        self.clientInfo = clientInfo ?? HelloClientInfo(name: clientName, platform: "ios")
        self.capabilities = capabilities
        switch credential {
        case .password(let p): auth = Auth(kind: "password", password: p)
        case .localCredential(let t): auth = Auth(kind: "localCredential", token: t)
        case nil: auth = nil
        }
    }

    /// The daemon's provider list is gated on the app version we advertise (see
    /// `paseoProviderAwareAppVersion`). The marketing version in the bundle can be lower than that
    /// gate — an early app build is not an old client — so the hello never claims less than the
    /// protocol behavior this client actually has. Versions at or above the floor pass through.
    private static func wireAppVersion(_ appVersion: String?) -> String {
        guard let appVersion, isAtLeast(appVersion, paseoProviderAwareAppVersion) else {
            return paseoProviderAwareAppVersion
        }
        return appVersion
    }

    /// Numeric dotted-version comparison, ignoring prerelease suffixes, same rule as the daemon.
    private static func isAtLeast(_ version: String, _ minimum: String) -> Bool {
        let base = version.split(separator: "-", maxSplits: 1).first.map(String.init) ?? version
        let parts = base.split(separator: ".").map { Int($0) ?? 0 }
        let minimumParts = minimum.split(separator: ".").map { Int($0) ?? 0 }
        for index in minimumParts.indices {
            let value = index < parts.count ? parts[index] : 0
            let required = minimumParts[index]
            if value > required { return true }
            if value < required { return false }
        }
        return true
    }
}

/// Sent instead of `server_info` when the hello is refused (then the socket closes with 4401).
public struct HelloRejected: Decodable, Sendable, Error {
    /// `password_required`, `incorrect_password`, `incompatible_protocol`.
    public var reason: String
}

/// `{"type":"session","message":{"type":"status","payload":{"status":"server_info",…}}}`.
/// Arrives once after a successful hello. `features` gates optional capabilities: check it in one
/// place (the store) and expose a clean flag to features, never branch on it in views.
public struct ServerInfo: Decodable, Sendable, Hashable {
    public var serverId: String
    public var hostname: String?
    /// Best-effort hardware kind detected by the daemon (`"laptop"`, `"mini"`, `"cloud"`, …),
    /// used by the Auto host icon. Loose optional string so unknown future kinds stay parseable
    /// (upstream `ServerInfoSchema.machineKind`, messages.ts:4057-4059).
    public var machineKind: String?
    public var version: String?
    public var protocolVersion: Int?
    /// A daemon bundled with Paseo Desktop. It advertises self-update but refuses to run it;
    /// the Desktop app updates it instead (`messages.ts:4064-4065`).
    public var desktopManaged: Bool?
    public var permissions: [String]?
    public var features: [String: JSONValue]?
    /// Daemon readiness per capability (`capabilities.voice`, absent on old daemons).
    public var capabilities: ServerCapabilities?

    public func hasFeature(_ name: String) -> Bool { features?[name] == .bool(true) }

    /// In-chat provider switching (daemon v0.18.0). Absent on 0.17.4, where every switch control
    /// stays hidden and `agent.provider.switch.request` is never sent.
    public var supportsProviderSwitching: Bool { hasFeature("providerSwitching") }

    /// Mid-turn messages queue behind the running turn (daemon `features.agentMessageQueue`).
    /// Until it is present the provider picker is disabled while the agent runs, because a switch
    /// cannot be queued behind that turn.
    public var supportsAgentMessageQueue: Bool { hasFeature("agentMessageQueue") }

    /// Realtime voice readiness, when the daemon reports it (`isUsable` mirrors
    /// `resolveVoiceUnavailableMessage` returning nil).
    public var voiceReadiness: ServerCapabilityState? { capabilities?.voice?.voice }

    /// Whether this daemon says realtime voice mode is usable right now.
    public var isVoiceAvailable: Bool { voiceReadiness?.isUsable == true }

    /// Dictation readiness, when the daemon reports it (`use-is-dictation-ready.ts`). Absent
    /// on old daemons, where dictation falls back to the connected/legacy rule.
    public var dictationReadiness: ServerCapabilityState? { capabilities?.dictationReadiness }
}
