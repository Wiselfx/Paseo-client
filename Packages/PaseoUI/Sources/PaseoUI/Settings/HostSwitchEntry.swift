#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore
import SwiftUI

/// One saved daemon in the host picker / hosts list. The app builds these from its store.
public struct HostSwitchEntry: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let label: String
    /// Full `ws(s)://host:port/ws` URL — never contains credentials. For relay hosts this
    /// is the relay endpoint (`host:port`), not a WebSocket URL.
    public let urlLine: String
    public let lastConnectedAt: Date?
    /// The host this session is talking to.
    public let isCurrent: Bool
    /// True when this saved host pairs through the E2EE relay (R18).
    public let isRelay: Bool
    /// Every saved route this device can use to reach the host (ST11). A relay host may also
    /// carry a direct route merged from the same daemon; a direct host has its one route.
    /// Upstream `HostProfile.connections`
    /// (packages/app/src/types/host-connection.ts:60-68).
    public let routes: [Route]
    /// This device's icon, colour and badge choice for the host.
    public let appearance: HostAppearance

    public init(
        id: UUID, label: String, urlLine: String, lastConnectedAt: Date?, isCurrent: Bool,
        isRelay: Bool = false, routes: [Route] = [],
        appearance: HostAppearance = HostAppearance()
    ) {
        self.id = id
        self.label = label
        self.urlLine = urlLine
        self.lastConnectedAt = lastConnectedAt
        self.isCurrent = isCurrent
        self.isRelay = isRelay
        self.routes = routes
        self.appearance = appearance
    }

    /// One connection route, as the host detail page lists it. Upstream `ClientHostRouteRow`
    /// reads the same fields off `HostConnection` (ST11).
    public struct Route: Identifiable, Hashable, Sendable {
        /// The display kind upstream derives in `hosts/connection-display.ts` (`describeHostConnection`).
        /// This client saves relay and direct routes only, so tailnet addresses are the one
        /// direct subtype it can name.
        public enum Kind: Sendable, Hashable {
            case relay
            case direct
            case tailscale
        }

        /// Upstream's connection id: `relay:<endpoint>` / `relay:wss:<endpoint>`, or
        /// `direct:<host:port>`. Remove acts on this id.
        public let id: String
        public let kind: Kind
        /// The endpoint as shown; a standard web port is dropped (upstream
        /// `formatConnectionEndpoint`).
        public let endpoint: String
        /// True when this is the route the live session uses. This client holds one connection
        /// at a time, so only the current host's chosen route is ever active.
        public let isActive: Bool

        public init(id: String, kind: Kind, endpoint: String, isActive: Bool) {
            self.id = id
            self.kind = kind
            self.endpoint = endpoint
            self.isActive = isActive
        }

        /// Upstream `settings.host.connectionKinds` (en.ts): relay, direct and tailscale here.
        public var title: String {
            switch kind {
            case .relay: "Relay"
            case .direct: "Direct"
            case .tailscale: "Tailscale"
            }
        }

        /// Classifies a saved direct endpoint. Upstream `isTailscaleEndpoint`
        /// (hosts/connection-display.ts:49-72): MagicDNS `.ts.net` names, the CGNAT
        /// 100.64.0.0/10 range and the `fd7a:115c:a1e0:` IPv6 prefix are Tailscale.
        public static func classifyDirectEndpoint(_ endpoint: String) -> Kind {
            isTailscaleHost(host(of: endpoint)) ? .tailscale : .direct
        }

        /// Upstream `formatConnectionEndpoint` (hosts/connection-display.ts:16-19): the secure
        /// and plain web ports carry no information, so they are dropped from the display.
        public static func displayEndpoint(_ endpoint: String) -> String {
            if endpoint.hasSuffix(":443") { return String(endpoint.dropLast(4)) }
            if endpoint.hasSuffix(":80") { return String(endpoint.dropLast(3)) }
            return endpoint
        }

        // MARK: Endpoint parsing (upstream hosts/connection-display.ts:21-47)

        /// The host part of an endpoint: no scheme, path or user info, brackets around an
        /// IPv6 literal removed. With no port, or a bare multi-colon IPv6 address, the whole
        /// authority is the host.
        private static func host(of endpoint: String) -> String {
            var trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let scheme = trimmed.range(of: "://") {
                trimmed = String(trimmed[scheme.upperBound...])
            }
            if let slash = trimmed.firstIndex(of: "/") {
                trimmed = String(trimmed[..<slash])
            }
            if let at = trimmed.lastIndex(of: "@") {
                trimmed = String(trimmed[trimmed.index(after: at)...])
            }
            if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
            }
            let firstColon = trimmed.firstIndex(of: ":")
            let lastColon = trimmed.lastIndex(of: ":")
            guard let firstColon, firstColon == lastColon else { return trimmed }
            return String(trimmed[..<firstColon])
        }

        private static func isTailscaleHost(_ host: String) -> Bool {
            if host.hasSuffix(".ts.net"), host.count > ".ts.net".count { return true }
            if host.hasPrefix("fd7a:115c:a1e0:") { return true }
            let parts = host.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 4,
                parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isNumber } })
            else { return false }
            // Upstream `isTailscaleIpv4` rejects the address unless *every* octet is 0...255, so
            // `100.64.300.1` is Direct there and must be Direct here too.
            let octets = parts.compactMap { Int($0) }
            guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else {
                return false
            }
            // RFC 6598 CGNAT, the range Tailscale assigns: 100.64.0.0/10.
            return octets[0] == 100 && (64...127).contains(octets[1])
        }
    }
}
#endif
