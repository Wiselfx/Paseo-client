import Foundation

// The daemon's own status: who is running, and (on daemons that support it) the host's Tailscale
// listener. One type serves two readers, the update flow (pid/version to prove a restart) and the
// Devices page (the `tailscale` subset), so both share this declaration.
//
// Source: messages.ts `DaemonGetStatusRequestSchema` (:1610), `DaemonGetStatusResponseSchema`
// (:5714). Gated on `features.daemonStatusRpc`; the `tailscale` field additionally needs
// `features.tailscale`. The response carries many daemon facts this client does not read;
// `Decodable` ignores them.
//
// MERGE NOTE: `Packages/PaseoCore/Sources/PaseoProtocol/DaemonUpdate.swift` on
// `parity/settings-daemon-update` declares its own `DaemonGetStatusRequest`. When that branch
// merges, delete that copy and keep this one: its `Response` is a superset of both readers'
// fields and `includeProviders` is `Bool?` as the daemon schema allows.
public struct DaemonGetStatusRequest: PaseoRequest {
    public static let type = "daemon.get_status.request"
    public static let responseType = "daemon.get_status.response"
    public var requestId = ""
    /// The daemon need not probe provider CLIs when false; every field is still answered.
    public var includeProviders: Bool?

    public init(includeProviders: Bool? = nil) {
        self.includeProviders = includeProviders
    }

    // Source: messages.ts `DaemonGetStatusResponseSchema`
    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var serverId: String
        public var version: String?
        /// The worker process. A restart replaces it, so a changed pid is the replacement signal.
        public var pid: Int
        /// Absent on daemons older than v0.16.0.
        public var tailscale: TailscaleStatus?

        /// `tailscale` defaults to nil so the update flow's construction sites (which predate
        /// the field) keep compiling after the branches merge.
        public init(
            requestId: String, serverId: String, version: String?, pid: Int,
            tailscale: TailscaleStatus? = nil
        ) {
            self.requestId = requestId
            self.serverId = serverId
            self.version = version
            self.pid = pid
            self.tailscale = tailscale
        }
    }
}
