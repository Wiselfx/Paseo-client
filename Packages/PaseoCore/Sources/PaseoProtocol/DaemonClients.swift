import Foundation

// Connected clients and inbound daemon links for Settings → Host → Devices.
// Source: packages/protocol/src/daemon-clients.ts, `daemon-permissions.ts` and the
// `hello.clientInfo` field in `messages.ts` (upstream 914143e8b0). Everything here tolerates
// unknown values so a newer daemon never breaks the card; the whole feature is gated on
// `features.connectedClients` (daemon v0.19.0).

/// `DaemonPermissionSchema`. Unknown permission names decode as `.unknown` and are carried
/// through untouched.
public enum DaemonPermission: Sendable, Hashable, Codable {
    case daemonRead, daemonManage, tunnelManage, accessManage, workspaceRead, workspaceWrite,
        workspaceManage, automationManage, hubExecute
    case unknown(String)

    /// `DAEMON_PERMISSIONS`, in the daemon's order. Full access means every one of these.
    public static let all: [DaemonPermission] = [
        .daemonRead, .daemonManage, .tunnelManage, .accessManage, .workspaceRead,
        .workspaceWrite, .workspaceManage, .automationManage, .hubExecute,
    ]

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "daemon.read": self = .daemonRead
        case "daemon.manage": self = .daemonManage
        case "tunnel.manage": self = .tunnelManage
        case "access.manage": self = .accessManage
        case "workspace.read": self = .workspaceRead
        case "workspace.write": self = .workspaceWrite
        case "workspace.manage": self = .workspaceManage
        case "automation.manage": self = .automationManage
        case "hub.execute": self = .hubExecute
        case let other: self = .unknown(other)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wireValue)
    }

    public var wireValue: String {
        switch self {
        case .daemonRead: "daemon.read"
        case .daemonManage: "daemon.manage"
        case .tunnelManage: "tunnel.manage"
        case .accessManage: "access.manage"
        case .workspaceRead: "workspace.read"
        case .workspaceWrite: "workspace.write"
        case .workspaceManage: "workspace.manage"
        case .automationManage: "automation.manage"
        case .hubExecute: "hub.execute"
        case .unknown(let raw): raw
        }
    }
}

/// `WSClientTypeSchema`. Unknown kinds decode as `.unknown`.
public enum DaemonClientType: Sendable, Hashable, Codable {
    case mobile, browser, cli, mcp, hub
    case unknown(String)

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "mobile": self = .mobile
        case "browser": self = .browser
        case "cli": self = .cli
        case "mcp": self = .mcp
        case "hub": self = .hub
        case let other: self = .unknown(other)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wireValue)
    }

    public var wireValue: String {
        switch self {
        case .mobile: "mobile"
        case .browser: "browser"
        case .cli: "cli"
        case .mcp: "mcp"
        case .hub: "hub"
        case .unknown(let raw): raw
        }
    }
}

/// `DaemonSessionTransportSchema`. Unknown values decode as `.unknown`.
public enum DaemonSessionTransport: Sendable, Hashable, Codable {
    case localIPC, local, tailscale, direct, relay, via, hub
    case unknown(String)

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "local_ipc": self = .localIPC
        case "local": self = .local
        case "tailscale": self = .tailscale
        case "direct": self = .direct
        case "relay": self = .relay
        case "via": self = .via
        case "hub": self = .hub
        case let other: self = .unknown(other)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wireValue)
    }

    public var wireValue: String {
        switch self {
        case .localIPC: "local_ipc"
        case .local: "local"
        case .tailscale: "tailscale"
        case .direct: "direct"
        case .relay: "relay"
        case .via: "via"
        case .hub: "hub"
        case .unknown(let raw): raw
        }
    }
}

/// `DaemonSessionSummarySchema` — one connected client, or one inbound daemon link when
/// `servesHostLink` is true.
public struct DaemonSessionSummary: Decodable, Sendable, Hashable, Identifiable {
    public var sessionId: String
    public var principalId: String
    public var isCurrentSession: Bool
    public var name: String?
    public var platform: String?
    public var clientType: DaemonClientType
    public var appVersion: String?
    public var transport: DaemonSessionTransport
    public var viaSessionId: String?
    public var servesHostLink: Bool?
    public var permissions: [DaemonPermission]
    public var connectedAt: String
    public var socketCount: Int

    public var id: String { sessionId }
}

/// `DaemonClientsSnapshotSchema`: the whole set of connected sessions.
public struct DaemonClientsSnapshot: Decodable, Sendable, Hashable {
    public var sessions: [DaemonSessionSummary]
}

/// `DaemonClientsListRequestSchema`. `observe` asks the daemon to keep pushing
/// `daemon.clients.changed` under the returned `subscriptionId`.
public struct DaemonClientsListRequest: PaseoRequest {
    public static let type = "daemon.clients.list.request"
    public static let responseType = "daemon.clients.list.response"
    public var requestId = ""
    public var observe: Bool?
    public var includeInternal: Bool?

    public init(observe: Bool? = nil, includeInternal: Bool? = nil) {
        self.observe = observe
        self.includeInternal = includeInternal
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var subscriptionId: String?
        public var sessions: [DaemonSessionSummary]
    }
}

/// `DaemonClientsChangedSchema` — a pushed snapshot for an observe subscription.
public struct DaemonClientsChanged: Decodable, Sendable {
    public var subscriptionId: String
    public var sessions: [DaemonSessionSummary]
}

/// `HelloClientInfoSchema`: what this device calls itself in the hello. Older daemons ignore it.
public struct HelloClientInfo: Encodable, Sendable, Hashable {
    public var name: String?
    public var platform: String?

    public init(name: String? = nil, platform: String? = "ios") {
        // The schema caps the name at 128 characters.
        self.name = name.map { String($0.prefix(128)) }
        self.platform = platform
    }
}
