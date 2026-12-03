#if canImport(UIKit)
import Foundation
import PaseoStore

/// The Direct connection step's input, upstream `hosts/add-host/internal/direct-connection.ts`
/// (96fee23fbd). The mode is the input: the hidden mode keeps no values, so Connect can only
/// read what the user sees.
public enum DirectConnectionInput: Equatable, Sendable {
    public enum Mode: String, Equatable, Sendable {
        case form
        case uri
    }

    public struct Form: Equatable, Sendable {
        public var host: String
        public var port: String
        public var useTLS: Bool
        public var password: String

        public init(host: String, port: String, useTLS: Bool, password: String) {
            self.host = host
            self.port = port
            self.useTLS = useTLS
            self.password = password
        }
    }

    public struct URI: Equatable, Sendable {
        public var uri: String
        /// The password a host asked for after Connect. Nil until a host rejects the connection.
        public var prompt: PasswordPrompt?

        public init(uri: String, prompt: PasswordPrompt? = nil) {
            self.uri = uri
            self.prompt = prompt
        }
    }

    public struct PasswordPrompt: Equatable, Sendable {
        public var host: String
        public var password: String

        public init(host: String, password: String) {
            self.host = host
            self.password = password
        }
    }

    case form(Form)
    case uri(URI)

    /// Upstream `DEFAULT_PORT`.
    public static let defaultPort = "6767"

    public static func open() -> DirectConnectionInput {
        .form(Form(host: "", port: defaultPort, useTLS: false, password: ""))
    }

    public var mode: Mode {
        switch self {
        case .form: .form
        case .uri: .uri
        }
    }

    /// Whether the URI is one of the daemon's three pairing formats; a pairing link stays a URI.
    public var isPairingLink: Bool {
        guard case .uri(let input) = self else { return false }
        return Self.looksLikePairingLink(input.uri)
    }

    public var canSwitchToForm: Bool {
        switch self {
        case .form: true
        case .uri: !isPairingLink
        }
    }

    /// Converts to the other mode. A form builds its URI as text, so an invalid port carries
    /// over and Connect reports it; a URI parses leniently, defaulting the port to 6767.
    /// A pairing link cannot become a form.
    public func switching(to target: Mode) -> DirectConnectionInput {
        guard target != mode else { return self }
        switch self {
        case .form(let form):
            return .uri(URI(uri: Self.formToURI(form), prompt: nil))
        case .uri(let input):
            guard canSwitchToForm else { return self }
            return .form(Self.uriToForm(input.uri))
        }
    }

    /// A URI typed or pasted into Host moves to URI mode, where its query and pairing data count.
    public func editingHost(_ text: String) -> DirectConnectionInput {
        guard case .form(var form) = self else { return self }
        if Self.looksLikeURI(text) {
            return .uri(
                URI(uri: text.trimmingCharacters(in: .whitespacesAndNewlines), prompt: nil))
        }
        form.host = text
        return .form(form)
    }

    /// Editing the URI to point at another host drops the password typed for the previous one.
    /// An incomplete target keeps the prompt (the user is still editing the same address).
    public func editingURI(_ text: String) -> DirectConnectionInput {
        guard case .uri(var input) = self else { return self }
        let target = Self.uriHostLabel(text)
        if let prompt = input.prompt, let target, target != prompt.host {
            input.prompt = nil
        }
        input.uri = text
        return .uri(input)
    }

    public func promptingForPassword() -> DirectConnectionInput {
        guard case .uri(var input) = self, input.prompt == nil else { return self }
        input.prompt = PasswordPrompt(
            host: Self.uriHostLabel(input.uri) ?? "host", password: "")
        return .uri(input)
    }

    /// The URI mode's password prompt, if a host asked for one.
    public var passwordPrompt: PasswordPrompt? {
        if case .uri(let input) = self { return input.prompt }
        return nil
    }

    public func editingPromptPassword(_ password: String) -> DirectConnectionInput {
        guard case .uri(var input) = self, input.prompt != nil else { return self }
        input.prompt?.password = password
        return .uri(input)
    }

    // MARK: Conversion (upstream formToUri / uriToForm)

    /// Builds the URI as text, not through the strict validator, so an invalid port carries over.
    public static func formToURI(_ form: Form) -> String {
        let normalized = normalizeHost(form.host)
        guard !normalized.host.isEmpty else { return "" }
        let host = normalized.isIPv6 ? "[\(normalized.host)]" : normalized.host
        let port = normalized.port ?? form.port.trimmingCharacters(in: .whitespaces)
        var query: [String] = []
        if form.useTLS { query.append("ssl=true") }
        if !form.password.isEmpty { query.append("password=" + queryEncode(form.password)) }
        let suffix = query.isEmpty ? "" : "?" + query.joined(separator: "&")
        return "tcp://\(host):\(port)\(suffix)"
    }

    /// Parses a typed URI leniently: a missing port defaults to 6767 and an invalid port stays
    /// text. Pairing links never reach here (`canSwitchToForm`).
    public static func uriToForm(_ uri: String) -> Form {
        let address = splitURI(uri)
        guard !address.host.isEmpty else {
            return Form(host: "", port: defaultPort, useTLS: false, password: "")
        }
        // This client also accepts the `ws(s)://` form it stores on saved hosts, so the scheme
        // can select TLS even though upstream's tcp-only form uses `ssl=true`.
        let secureScheme = uri.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .hasPrefix("wss://")
        let tls = secureScheme || address.query.first { $0.name == "ssl" }?.value == "true"
        let password = address.query.first { $0.name == "password" }?.value ?? ""
        return Form(
            host: address.host, port: address.port ?? defaultPort, useTLS: tls, password: password)
    }

    // MARK: Parsing helpers

    private struct Address {
        var host: String
        var port: String?
        var isIPv6: Bool
        var query: [(name: String, value: String?)]
    }

    private static func looksLikePairingLink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasPrefix("relay://")
            || trimmed.contains("#connect=") || trimmed.contains("#offer=")
    }

    private static func looksLikeURI(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasPrefix("tcp://") || looksLikePairingLink(trimmed)
    }

    /// A lenient split of `[scheme://]host[:port][/path][?query]`; never throws.
    private static func splitURI(_ uri: String) -> Address {
        var rest = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = rest.range(
            of: "^[a-zA-Z][a-zA-Z0-9+.-]*://", options: .regularExpression)
        {
            rest.removeSubrange(scheme)
        }
        var query: String?
        if let mark = rest.firstIndex(of: "?") {
            var queryText = String(rest[rest.index(after: mark)...])
            if let fragment = queryText.firstIndex(of: "#") {
                queryText = String(queryText[..<fragment])
            }
            query = queryText
            rest = String(rest[..<mark])
        }
        let authorityPart = rest.split(whereSeparator: {
            $0 == "/" || $0 == "?" || $0 == "#"
        }).first
        let authority = authorityPart.map { String($0) } ?? ""
        // Upstream's URLSearchParams decodes `+` as a space; URLComponents does not.
        let items = query.map { queryItems($0) } ?? []

        if authority.hasPrefix("["), let close = authority.firstIndex(of: "]") {
            let host = String(authority[authority.index(after: authority.startIndex)..<close])
            let after = authority[authority.index(after: close)...]
            let port = after.hasPrefix(":") ? String(after.dropFirst()) : ""
            return Address(host: host, port: port.isEmpty ? nil : port, isIPv6: true, query: items)
        }
        let parts = authority.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2 {
            let port = String(parts[1])
            return Address(
                host: String(parts[0]), port: port.isEmpty ? nil : port, isIPv6: false,
                query: items)
        }
        return Address(host: authority, port: nil, isIPv6: parts.count > 2, query: items)
    }

    /// Normalizes a pasted `host:port` or URL in Host to a bare host and optional port.
    private struct NormalizedHost {
        var host: String
        var port: String?
        var isIPv6: Bool
    }

    private static func normalizeHost(_ input: String) -> NormalizedHost {
        var host = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = host.range(
            of: "^[a-zA-Z][a-zA-Z0-9+.-]*://", options: .regularExpression)
        {
            host.removeSubrange(scheme)
        }
        if let suffix = host.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            host = String(host[..<suffix])
        }
        if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
            let inner = String(host[host.index(after: host.startIndex)..<close])
            let after = host[host.index(after: close)...]
            let port = after.hasPrefix(":") ? String(after.dropFirst()) : ""
            return NormalizedHost(
                host: inner, port: port.isEmpty ? nil : port, isIPv6: true)
        }
        let parts = host.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2 {
            let port = String(parts[1])
            return NormalizedHost(
                host: String(parts[0]), port: port.isEmpty ? nil : port, isIPv6: false)
        }
        return NormalizedHost(host: host, port: nil, isIPv6: parts.count > 2)
    }

    /// The `host:port` a password prompt names, or the pairing link's server id.
    private static func uriHostLabel(_ uri: String) -> String? {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        if looksLikePairingLink(trimmed) {
            return pairingServerID(trimmed)
        }
        let address = splitURI(trimmed)
        guard !address.host.isEmpty, let port = address.port else { return nil }
        return address.isIPv6 ? "[\(address.host)]:\(port)" : "\(address.host):\(port)"
    }

    /// The server id a pairing link names, parsed leniently: the prompt only needs the label,
    /// so an offer whose key this client would reject still names its host.
    private static func pairingServerID(_ text: String) -> String? {
        if let range = text.range(of: ConnectionOffer.connectFragmentPrefix) {
            let encoded = String(text[range.upperBound...])
            guard let decoded = encoded.removingPercentEncoding else { return nil }
            return pairingServerID(decoded)
        }
        if text.lowercased().hasPrefix("relay://") {
            guard let components = URLComponents(string: text) else { return nil }
            let id = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : id
        }
        guard let range = text.range(of: ConnectionOffer.offerFragmentPrefix) else { return nil }
        var encoded = String(text[range.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        encoded = encoded.replacing("-", with: "+").replacing("_", with: "/")
        while encoded.count % 4 != 0 { encoded += "=" }
        guard let data = Data(base64Encoded: encoded),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let serverID = object["serverId"] as? String, !serverID.isEmpty
        else { return nil }
        return serverID
    }

    private static func queryItems(_ query: String) -> [(name: String, value: String?)] {
        let encoded = query.replacing("+", with: "%20")
        guard let components = URLComponents(string: "https://placeholder/?\(encoded)") else {
            return []
        }
        return (components.queryItems ?? []).map { (name: $0.name, value: $0.value) }
    }

    /// `application/x-www-form-urlencoded`, as upstream's `URLSearchParams` writes it.
    private static func queryEncode(_ value: String) -> String {
        let hex = Array("0123456789ABCDEF")
        var out = ""
        for byte in value.utf8 {
            switch byte {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2A, 0x2D, 0x2E, 0x5F:
                out.append(Character(UnicodeScalar(byte)))
            case 0x20:
                out.append("+")
            default:
                out.append("%")
                out.append(hex[Int(byte >> 4)])
                out.append(hex[Int(byte & 0x0F)])
            }
        }
        return out
    }
}
#endif
