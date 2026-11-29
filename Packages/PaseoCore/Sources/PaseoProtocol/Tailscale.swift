import Foundation

// Tailscale on the daemon's machine: whether the host is reachable over the tailnet, the address
// another device on that tailnet adds, and the switch that adds or removes the tailnet listener.
//
// Source: packages/protocol/src/messages.ts `TailscaleStatusSchema`, `DaemonTailscaleSetRequestSchema`,
// `DaemonTailscaleSetResponseSchema`, `DaemonGetStatusRequestSchema`,
// `DaemonGetStatusResponseSchema` (messages.ts:1602, :5687, :5703, :5714).
//
// COMPAT(tailscale): added in daemon v0.16.0. `server_info.features.tailscale` is the gate
// (messages.ts:4132, websocket-server.ts:2198); a host without it still shows the row, disabled,
// with an update link (upstream `tailscale-row.tsx`).
//
// The identifier of the *source connection* matters: turning Tailscale off can cut the socket this
// request arrived on. The host says so per request (`disconnectsCurrentConnection`), and asking it
// to go ahead despite that needs `confirmed: true` (`daemon-config-store.ts:651-685`).

/// What the host reports about its tailnet listener. Upstream `TailscaleStatusSchema.state`.
public enum TailscaleState: String, Decodable, Sendable, Equatable {
    /// The Tailscale CLI/daemon is not installed or not running on the host.
    case unavailable
    /// Installed and running, but the host is not listening on the tailnet.
    case off
    /// The listener is being added (the address may still be binding).
    case waiting
    /// The host is listening on the tailnet at `address`.
    case on
}

/// Why the host cannot change its tailnet listener. Upstream checks `lockedBy` after state.
public enum TailscaleLock: String, Decodable, Sendable, Equatable {
    /// The main listener is already on a tailnet address (or is a socket); extra listeners follow it.
    case main
    /// The command that starts the host pins the listen addresses; settings cannot change them.
    case launch
}

/// Source: messages.ts `TailscaleStatusSchema`.
public struct TailscaleStatus: Decodable, Sendable, Equatable {
    /// The host's tailnet IPv4, when Tailscale is running.
    public var ip: String?
    /// `ip:port` the app should enter on another tailnet device. Nil unless state is `.on`.
    public var address: String?
    public var state: TailscaleState
    public var lockedBy: TailscaleLock?
    /// COMPAT(tailscale): `true` when the main listener is a Unix socket or named pipe, so no
    /// tailnet listener can be added. Older daemons omit it and report `lockedBy: "main"` instead.
    public var mainIsSocket: Bool?
    /// True when turning Tailscale off would close the socket this request arrived on.
    public var disconnectsCurrentConnection: Bool?

    public init(
        ip: String? = nil, address: String? = nil, state: TailscaleState,
        lockedBy: TailscaleLock? = nil, mainIsSocket: Bool? = nil,
        disconnectsCurrentConnection: Bool? = nil
    ) {
        self.ip = ip
        self.address = address
        self.state = state
        self.lockedBy = lockedBy
        self.mainIsSocket = mainIsSocket
        self.disconnectsCurrentConnection = disconnectsCurrentConnection
    }

    /// The hint under the row's title (upstream `tailscale-hint.ts`). A socket is why Tailscale
    /// cannot be on, even when the launch command also pins the address, so it is checked first.
    public var hint: String {
        switch state {
        case .unavailable: return "Tailscale is not running on this host"
        case .waiting: return "Waiting for Tailscale to start on this host"
        case .off, .on:
            if mainIsSocket == true { return "Off, because this host listens on a local socket" }
            if lockedBy == .launch { return "Controlled by the command that starts this host" }
            if lockedBy == .main {
                return "Always on, because this host already accepts Tailscale connections"
            }
            return "Direct over your tailnet, enter an address"
        }
    }
}

/// Source: messages.ts `DaemonTailscaleSetRequestSchema`.
public struct DaemonTailscaleSetRequest: PaseoRequest {
    public static let type = "daemon.tailscale.set.request"
    public static let responseType = "daemon.tailscale.set.response"
    public var requestId = ""
    public var enabled: Bool
    /// Set only for the second attempt after the host asked for confirmation.
    public var confirmed: Bool

    public init(enabled: Bool, confirmed: Bool = false) {
        self.enabled = enabled
        self.confirmed = confirmed
    }

    // Source: messages.ts `DaemonTailscaleSetResponseSchema`.
    public struct Response: Decodable, Sendable {
        public var requestId: String
        /// The change was not applied: turning it off would cut this very connection. Ask, then
        /// repeat with `confirmed: true`.
        public var confirmationRequired: Bool
        /// The host's status after the attempt (unchanged when confirmation is required).
        public var tailscale: TailscaleStatus

        public init(
            requestId: String, confirmationRequired: Bool, tailscale: TailscaleStatus
        ) {
            self.requestId = requestId
            self.confirmationRequired = confirmationRequired
            self.tailscale = tailscale
        }
    }
}

/// Source: messages.ts `DaemonGetStatusRequestSchema`, `DaemonGetStatusResponseSchema`.
/// Gated on `features.daemonStatusRpc`; the `tailscale` field additionally needs
/// `features.tailscale`. The response carries many daemon facts this client does not read;
/// `Codable` ignores them.
public struct DaemonGetStatusRequest: PaseoRequest {
    public static let type = "daemon.get_status.request"
    public static let responseType = "daemon.get_status.response"
    public var requestId = ""
    /// The app never renders provider availability here; skipping the probe keeps the 2 s status
    /// poll cheap (upstream `getDaemonStatus({ includeProviders: false })`).
    public var includeProviders: Bool

    public init(includeProviders: Bool = false) {
        self.includeProviders = includeProviders
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        /// Absent on daemons older than v0.16.0.
        public var tailscale: TailscaleStatus?

        public init(requestId: String, tailscale: TailscaleStatus?) {
            self.requestId = requestId
            self.tailscale = tailscale
        }
    }
}
