import Foundation

// Tunnel providers and workspace service tunnels.
//
// Source: packages/protocol/src/tunnels.ts (`TunnelStabilitySchema`,
// `TunnelExposureStateSchema`, `TunnelProviderAvailabilitySchema`, `TunnelProviderInfoSchema`,
// `WorkspaceScriptTunnelSchema`, `TunnelProvidersListRequestSchema`,
// `TunnelProvidersListResponseSchema`) and messages.ts
// (`WorkspaceScriptTunnelOpenRequestSchema`, `WorkspaceScriptTunnelCloseRequestSchema`,
// `WorkspaceScriptTunnelOpenResponseMessageSchema`,
// `WorkspaceScriptTunnelCloseResponseMessageSchema`, the `workspaceScriptTunnels` feature).
//
// Gate: `features.workspaceScriptTunnels` (daemon v0.19.0). `features.tunnelProviders` alone is
// not enough: a v0.18 daemon advertises it but neither reports a script's tunnel nor closes it
// when the service stops.

// Source: tunnels.ts `TunnelStabilitySchema`.
public enum TunnelStability: Sendable, Hashable, Decodable {
    case ephemeral
    case stable
    case unknown(String)

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "ephemeral": self = .ephemeral
        case "stable": self = .stable
        case let other: self = .unknown(other)
        }
    }
}

// Source: tunnels.ts `TunnelExposureStateSchema`.
public enum TunnelExposureState: Sendable, Hashable, Decodable {
    case connecting
    case ready
    case reconnecting
    case error
    case closed
    case unknown(String)

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "connecting": self = .connecting
        case "ready": self = .ready
        case "reconnecting": self = .reconnecting
        case "error": self = .error
        case "closed": self = .closed
        case let other: self = .unknown(other)
        }
    }
}

// Source: tunnels.ts `TunnelProviderAvailabilitySchema`. A status this client does not know is
// tolerated as `.unknown` rather than failing the whole provider list.
public enum TunnelProviderAvailability: Sendable, Hashable, Decodable {
    case available(detail: String?)
    case unavailable(reason: String, installURL: String?, fixHint: String?)
    case unknown(String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    private enum K: String, CodingKey {
        case status, detail, reason, installUrl, fixHint
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        switch try c.decode(String.self, forKey: .status) {
        case "available":
            self = .available(detail: try c.decodeIfPresent(String.self, forKey: .detail))
        case "unavailable":
            self = .unavailable(
                reason: try c.decode(String.self, forKey: .reason),
                installURL: try c.decodeIfPresent(String.self, forKey: .installUrl),
                fixHint: try c.decodeIfPresent(String.self, forKey: .fixHint))
        case let other:
            self = .unknown(other)
        }
    }
}

// Source: tunnels.ts `TunnelProviderInfoSchema`.
public struct TunnelProviderInfo: Sendable, Hashable, Decodable, Identifiable {
    public var id: String
    public var pluginId: String
    public var label: String
    public var description: String?
    public var docsUrl: String?
    public var availability: TunnelProviderAvailability

    public init(
        id: String, pluginId: String, label: String, description: String? = nil,
        docsUrl: String? = nil, availability: TunnelProviderAvailability
    ) {
        self.id = id
        self.pluginId = pluginId
        self.label = label
        self.description = description
        self.docsUrl = docsUrl
        self.availability = availability
    }

    private enum K: String, CodingKey {
        case id, pluginId, label, description, docsUrl, availability
    }
}

// Source: tunnels.ts `WorkspaceScriptTunnelSchema`, carried by
// messages.ts `WorkspaceScriptPayloadSchema.tunnel`.
public struct WorkspaceScriptTunnel: Sendable, Hashable, Decodable {
    public var exposureId: String
    public var providerId: String
    public var state: TunnelExposureState
    public var url: String?
    public var stability: TunnelStability?
    public var detail: String?
    public var error: String?

    public init(
        exposureId: String, providerId: String, state: TunnelExposureState, url: String? = nil,
        stability: TunnelStability? = nil, detail: String? = nil, error: String? = nil
    ) {
        self.exposureId = exposureId
        self.providerId = providerId
        self.state = state
        self.url = url
        self.stability = stability
        self.detail = detail
        self.error = error
    }
}

// Source: messages.ts `TunnelProvidersListResponseMessageSchema` payload
// (`TunnelProvidersListResponseSchema` in tunnels.ts).
public struct TunnelProvidersListResponse: Sendable, Decodable {
    public var requestId: String
    public var providers: [TunnelProviderInfo]

    public init(requestId: String, providers: [TunnelProviderInfo]) {
        self.requestId = requestId
        self.providers = providers
    }
}

// Source: tunnels.ts `TunnelProvidersListRequestSchema`.
public struct TunnelProvidersListRequest: PaseoRequest {
    public static let type = "tunnel.providers.list.request"
    public static let responseType = "tunnel.providers.list.response"
    public var requestId = ""

    public init() {}

    public typealias Response = TunnelProvidersListResponse
}

// Source: messages.ts `WorkspaceScriptTunnelOpenRequestSchema`. The daemon builds the exposure
// id and slug and probes which loopback address the service accepts; the client only names the
// workspace, script and provider.
public struct OpenWorkspaceScriptTunnelRequest: PaseoRequest {
    public static let type = "workspace.script.tunnel.open.request"
    public static let responseType = "workspace.script.tunnel.open.response"
    public var requestId = ""
    public var workspaceId: String
    public var scriptName: String
    public var providerId: String

    public init(workspaceId: String, scriptName: String, providerId: String) {
        self.workspaceId = workspaceId
        self.scriptName = scriptName
        self.providerId = providerId
    }

    public typealias Response = WorkspaceScriptOperation
}

// Source: messages.ts `WorkspaceScriptTunnelCloseRequestSchema`.
public struct CloseWorkspaceScriptTunnelRequest: PaseoRequest {
    public static let type = "workspace.script.tunnel.close.request"
    public static let responseType = "workspace.script.tunnel.close.response"
    public var requestId = ""
    public var workspaceId: String
    public var scriptName: String

    public init(workspaceId: String, scriptName: String) {
        self.workspaceId = workspaceId
        self.scriptName = scriptName
    }

    public typealias Response = WorkspaceScriptOperation
}
