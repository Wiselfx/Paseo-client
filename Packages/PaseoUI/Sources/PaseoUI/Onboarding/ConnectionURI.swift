#if canImport(UIKit)
import Foundation

/// Parsing and validating the Advanced connection URI on the connect screen.
///
/// Upstream accepts `tcp://host:port?ssl=true` here (its storage form) and a pairing link.
/// This client dials WebSockets, so `tcp://` is normalized to `ws(s)://host[:port]/ws`;
/// `ws://` and `wss://` stay accepted because saved hosts store that form. A pairing link
/// (`relay://…`, or a URL carrying `#connect=` / `#offer=`, the same rule `PairingLink` uses)
/// is handed to the pairing sheet, not dialed directly.
public enum ConnectionURI {
    public struct Parsed: Equatable, Sendable {
        /// Complete URL, ready for `DaemonEndpoint(url:)`. Path is always `/ws`.
        public let url: URL
        public let host: String
        public let port: Int
        public let isTLS: Bool
        /// Host without brackets — the default label for a saved host.
        public let displayHost: String
        /// A `tcp://` URI may carry `?password=…`; never part of `url`, saved to the Keychain
        /// only after a successful connect.
        public let password: String?
    }

    public enum Result: Equatable {
        /// Nothing typed; the form falls back to host/port/TLS fields.
        case empty
        /// A pairing link: the connect screen opens the pairing sheet instead of connecting.
        case relay
        case valid(Parsed)
        case invalid(String)
    }

    /// Normalizes and validates the raw field. Empty input is `.empty`, not an error.
    public static func parse(_ raw: String) -> Result {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        // Upstream routes a pairing link in this field to the pairing flow (`relay://` or a
        // `#connect=` fragment); it is not a direct endpoint.
        if PairingLink.looksValid(trimmed) { return .relay }

        let lower = trimmed.lowercased()
        let isTCP = lower.hasPrefix("tcp://")
        let isSecureWebSocket = lower.hasPrefix("wss://")
        let isWebSocket = lower.hasPrefix("ws://")
        guard isTCP || isSecureWebSocket || isWebSocket else {
            return .invalid("Start with tcp://, ws:// or wss://.")
        }

        guard var components = URLComponents(string: trimmed), let rawHost = components.host else {
            return .invalid("That doesn't look like a host address.")
        }
        // `URLComponents` keeps an IPv6 host's brackets on this SDK; the display label and the
        // saved-host label are the bare address.
        let host =
            rawHost.hasPrefix("[") && rawHost.hasSuffix("]")
            ? String(rawHost.dropFirst().dropLast()) : rawHost
        let displayHost = host
        guard !displayHost.isEmpty else {
            return .invalid("The URI needs a host, e.g. tcp://example.com:6767?ssl=true.")
        }
        if components.user != nil || components.password != nil {
            return .invalid("The URI can't carry credentials; use the password field.")
        }
        if components.fragment != nil {
            return .invalid("The URI can't have a fragment.")
        }
        if let parsedPort = components.port, !(1...65535).contains(parsedPort) {
            return .invalid("The port must be between 1 and 65535.")
        }

        let isTLS: Bool
        let port: Int
        var password: String?
        if isTCP {
            // Upstream's canonical shape: the port is required, and `ssl=true` is the only
            // switch that selects TLS (no port 443 heuristic). `password` may ride in the
            // query; other query items are ignored, as upstream ignores them.
            guard let parsedPort = components.port else {
                return .invalid("The tcp:// URI needs a port, e.g. tcp://example.com:6767?ssl=true.")
            }
            port = parsedPort
            let items = components.queryItems ?? []
            isTLS = items.first { $0.name == "ssl" }?.value == "true"
            let rawPassword = items.first { $0.name == "password" }?.value
            password = (rawPassword?.isEmpty == false) ? rawPassword : nil
        } else {
            // Fragments were rejected above, so only a query can reach here.
            if components.query != nil {
                return .invalid("The URI can't have a query.")
            }
            let path = components.path
            if !path.isEmpty, path != "/ws", path != "/ws/" {
                return .invalid("The host listens at ws://…/ws (path is always /ws).")
            }
            isTLS = isSecureWebSocket
            port = components.port ?? (isTLS ? 443 : 80)
        }

        components.scheme = isTLS ? "wss" : "ws"
        components.path = "/ws"
        components.query = nil
        components.fragment = nil
        guard let url = components.url else {
            return .invalid("That doesn't look like a host address.")
        }
        return .valid(
            Parsed(
                url: url, host: displayHost, port: port, isTLS: isTLS,
                displayHost: displayHost, password: password))
    }

    /// Inline message for the field, or nil when the input is empty or valid.
    public static func validationError(_ raw: String) -> String? {
        if case .invalid(let message) = parse(raw) { return message }
        return nil
    }

    /// The normalized string stored on the saved host — stable and credential-free.
    public static func normalized(_ raw: String) -> String? {
        if case .valid(let parsed) = parse(raw) { return parsed.url.absoluteString }
        return nil
    }

    /// What may be persisted for the Advanced field — never a credential.
    ///
    /// A pairing link is a credential on its own, and a `tcp://` URI may carry `?password=`.
    /// Everything else is stored as typed so the field comes back on launch; a password query
    /// item is dropped, and a pairing link is not stored at all.
    public static func storable(_ raw: String) -> String {
        if case .relay = parse(raw) { return "" }
        guard
            var components = URLComponents(
                string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
            let items = components.queryItems,
            items.contains(where: { $0.name == "password" })
        else { return raw }
        let remaining = items.filter { $0.name != "password" }
        components.queryItems = remaining.isEmpty ? nil : remaining
        return components.string ?? ""
    }
}
#endif
