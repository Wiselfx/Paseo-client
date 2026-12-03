#if canImport(UIKit)
import Foundation
import Testing

@testable import PaseoUI

/// `ConnectionURI.parse` / `storable` (ST7): upstream's canonical `tcp://host:port?ssl=true`
/// shape, pairing links, and the `ws(s)://` form this client still stores on saved hosts.
/// Upstream reference: `packages/protocol/src/daemon-endpoints.test.ts`.
struct ConnectionURITests {
    private func valid(_ raw: String) -> ConnectionURI.Parsed? {
        guard case .valid(let value) = ConnectionURI.parse(raw) else { return nil }
        return value
    }

    private func isInvalid(_ raw: String) -> Bool {
        if case .invalid = ConnectionURI.parse(raw) { return true }
        return false
    }

    // MARK: tcp://

    @Test func tcpRequiresAPort() {
        #expect(isInvalid("tcp://example.com"))
        #expect(isInvalid("tcp://example.com?ssl=true"))
    }

    @Test func tcpWithoutSSLIsAPlainWebSocket() {
        let result = valid("tcp://localhost:6767")
        #expect(result?.url.absoluteString == "ws://localhost:6767/ws")
        #expect(result?.host == "localhost")
        #expect(result?.port == 6767)
        #expect(result?.isTLS == false)
        #expect(result?.password == nil)
    }

    @Test func tcpWithSSLIsASecureWebSocketOnTheSamePort() {
        let result = valid("tcp://example.com:6767?ssl=true")
        #expect(result?.url.absoluteString == "wss://example.com:6767/ws")
        #expect(result?.port == 6767)
        #expect(result?.isTLS == true)
    }

    @Test func sslIsTheOnlyTLSSwitch() {
        #expect(valid("tcp://example.com:6767?ssl=false")?.isTLS == false)
        #expect(valid("tcp://example.com:6767?foo=bar")?.isTLS == false)
        // Unknown query items are ignored, as upstream ignores them.
        #expect(valid("tcp://example.com:6767?foo=bar&ssl=true")?.isTLS == true)
    }

    @Test func noPort443Heuristic() {
        // Upstream replaced the port-443 heuristic with the explicit `ssl` switch.
        let result = valid("tcp://example.com:443")
        #expect(result?.isTLS == false)
        #expect(result?.url.absoluteString == "ws://example.com:443/ws")
    }

    @Test func passwordIsReturnedButNeverInTheURL() {
        let result = valid("tcp://example.com:6767?ssl=true&password=s3cret")
        #expect(result?.password == "s3cret")
        #expect(result?.url.absoluteString == "wss://example.com:6767/ws")
        #expect(result?.url.query == nil)
        // The form a saved host stores is credential-free too.
        #expect(
            ConnectionURI.normalized("tcp://example.com:6767?ssl=true&password=s3cret")
                == "wss://example.com:6767/ws")
    }

    @Test func emptyPasswordIsNil() {
        let result = valid("tcp://example.com:6767?password=")
        #expect(result != nil)
        #expect(result?.password == nil)
    }

    @Test func userinfoIsRejected() {
        #expect(isInvalid("tcp://user:secret@example.com:6767"))
        #expect(isInvalid("tcp://:secret@example.com:6767?ssl=true"))
    }

    @Test func ipv6HostKeepsItsBrackets() {
        let result = valid("tcp://[::1]:6767?ssl=true")
        #expect(result?.host == "::1")
        #expect(result?.displayHost == "::1")
        #expect(result?.url.absoluteString == "wss://[::1]:6767/ws")
    }

    // MARK: ws:// and wss://

    @Test func webSocketFormsAreStillAccepted() {
        let plain = valid("ws://example.com:6767/ws")
        #expect(plain?.url.absoluteString == "ws://example.com:6767/ws")
        #expect(plain?.isTLS == false)
        let secure = valid("wss://example.com/ws")
        #expect(secure?.url.absoluteString == "wss://example.com/ws")
        #expect(secure?.port == 443)
        #expect(secure?.isTLS == true)
    }

    @Test func webSocketQueryAndForeignPathAreRejected() {
        // The daemon always listens at /ws, and a credential cannot ride a ws:// URL.
        #expect(isInvalid("wss://example.com/ws?password=secret"))
        #expect(isInvalid("wss://example.com/other/ws"))
    }

    @Test func otherSchemesAreRejected() {
        #expect(isInvalid("http://example.com:6767"))
        #expect(isInvalid("example.com:6767"))
    }

    // MARK: Pairing links

    @Test func pairingLinksRouteToThePairingFlow() {
        #expect(ConnectionURI.parse("relay://relay.paseo.sh:443/abc?key=def") == .relay)
        #expect(ConnectionURI.parse("https://paseo.sh/app#connect=relay%3A%2F%2Fabc") == .relay)
        #expect(ConnectionURI.parse("https://paseo.sh/app#offer=eyJ2IjoyfQ") == .relay)
        #expect(ConnectionURI.parse("wss://example.com/ws") != .relay)
    }

    // MARK: Persisted field

    @Test func storableDropsThePasswordButKeepsTheRest() {
        #expect(
            ConnectionURI.storable("tcp://example.com:6767?ssl=true&password=s3cret")
                == "tcp://example.com:6767?ssl=true")
        #expect(
            ConnectionURI.storable("tcp://example.com:6767?password=s3cret")
                == "tcp://example.com:6767")
    }

    @Test func storableDropsPairingLinksEntirely() {
        // A pairing link is a credential on its own.
        #expect(ConnectionURI.storable("relay://relay.paseo.sh:443/abc?key=def&password=x") == "")
        #expect(ConnectionURI.storable("https://paseo.sh/app#connect=relay%3A%2F%2Fabc") == "")
    }

    @Test func storableKeepsCredentialFreeInputAsTyped() {
        #expect(ConnectionURI.storable("") == "")
        #expect(ConnectionURI.storable("wss://example.com:6767/ws") == "wss://example.com:6767/ws")
        #expect(
            ConnectionURI.storable("tcp://example.com:6767?ssl=true")
                == "tcp://example.com:6767?ssl=true")
    }

    // MARK: Direct connection Form / URI modes (96fee23fbd)

    private func form(
        host: String = "", port: String = "6767", useTLS: Bool = false, password: String = ""
    ) -> DirectConnectionInput {
        .form(.init(host: host, port: port, useTLS: useTLS, password: password))
    }

    private func uri(_ text: String) -> DirectConnectionInput {
        .uri(.init(uri: text))
    }

    @Test func directOpensAsAnEmptyFormOnTheDefaultPort() {
        #expect(
            DirectConnectionInput.open()
                == .form(.init(host: "", port: "6767", useTLS: false, password: "")))
    }

    @Test func formToURIBuildsTheExactAddress() {
        #expect(
            form(host: "192.168.1.20", useTLS: true, password: "pw")
                .switching(to: .uri)
                == uri("tcp://192.168.1.20:6767?ssl=true&password=pw"))
        // A host:port or URL pasted into Host overrides the port field.
        #expect(
            form(host: "myhost:7000").switching(to: .uri) == uri("tcp://myhost:7000"))
        #expect(
            form(host: "http://myhost:7000/").switching(to: .uri)
                == uri("tcp://myhost:7000"))
        // IPv6 is bracketed.
        #expect(
            form(host: "::1", port: "7000").switching(to: .uri) == uri("tcp://[::1]:7000"))
        // Reserved characters are form-encoded and come back intact.
        let encoded = form(host: "h", password: "a&b=c d").switching(to: .uri)
        #expect(encoded == uri("tcp://h:6767?password=a%26b%3Dc+d"))
        #expect(encoded.switching(to: .form) == form(host: "h", password: "a&b=c d"))
    }

    @Test func anInvalidPortCarriesOverSoConnectCanReportIt() {
        #expect(
            form(host: "host", port: "abc").switching(to: .uri) == uri("tcp://host:abc"))
        #expect(
            uri("tcp://host:abc").switching(to: .form)
                == form(host: "host", port: "abc"))
    }

    @Test func uriToFormParsesLenientlyAndRoundTrips() {
        #expect(DirectConnectionInput.uri(.init(uri: "")).switching(to: .form) == .open())
        #expect(
            uri("tcp://h:7443?ssl=true&password=x").switching(to: .form)
                == form(host: "h", port: "7443", useTLS: true, password: "x"))
        #expect(
            uri("tcp://myhost").switching(to: .form)
                == form(host: "myhost", port: "6767"))
        #expect(uri("myhost:70").switching(to: .form) == form(host: "myhost", port: "70"))
        #expect(
            uri("tcp://[::1]:7000?ssl=true").switching(to: .form)
                == form(host: "::1", port: "7000", useTLS: true))

        for input in [
            form(host: "example.paseo.test", port: "7443", useTLS: true, password: "secret"),
            form(host: "::1", port: "7000"),
            form(host: "h", port: "abc"),
        ] {
            #expect(input.switching(to: .uri).switching(to: .form) == input)
        }
    }

    @Test func aStoredSecureWebSocketKeepsTLSWhenSwitchingToForm() {
        // This client stores `ws(s)://` on saved hosts; the scheme selects TLS in the form.
        #expect(
            uri("wss://host:6767/ws").switching(to: .form)
                == form(host: "host", port: "6767", useTLS: true))
        #expect(
            uri("ws://host:6767/ws").switching(to: .form)
                == form(host: "host", port: "6767"))
    }

    @Test func aPairingLinkCannotSwitchToForm() {
        let relay = uri("relay://relay.paseo.test:443/srv_abc?key=daemon-key&ssl=true")
        #expect(!relay.canSwitchToForm)
        #expect(relay.switching(to: .form) == relay)
        #expect(!uri("https://app.paseo.sh/#connect=abc").canSwitchToForm)
        #expect(!uri("https://app.paseo.sh/#offer=eyJ2IjoyfQ").canSwitchToForm)
        #expect(uri("tcp://h:1").canSwitchToForm)
    }

    @Test func typingAURIOrPairingLinkInHostSwitchesMode() {
        for text in ["host:7000", "http://host:7000/", "[::1]:7000"] {
            #expect(DirectConnectionInput.open().editingHost(text) == form(host: text))
        }
        #expect(
            DirectConnectionInput.open().editingHost("tcp://h:7000?password=x")
                == uri("tcp://h:7000?password=x"))
        let relay = "relay://relay.paseo.test:443/srv_abc?key=daemon-key&ssl=true"
        #expect(DirectConnectionInput.open().editingHost(relay) == uri(relay))
        #expect(
            DirectConnectionInput.open().editingHost("https://app.paseo.sh/#connect=abc")
                == uri("https://app.paseo.sh/#connect=abc"))
    }

    @Test func editingTheURIToAnotherHostDropsThePromptPassword() {
        let prompted = uri("tcp://h:7000").promptingForPassword().editingPromptPassword("pw")
        #expect(prompted == .uri(.init(
            uri: "tcp://h:7000", prompt: .init(host: "h:7000", password: "pw"))))
        // Same target, or still incomplete: the prompt stays.
        #expect(prompted.editingURI("tcp://h:7000?ssl=true").promptEqual(prompted))
        #expect(prompted.editingURI("tcp://").promptEqual(prompted))
        // A different target drops it.
        #expect(prompted.editingURI("tcp://h:70").promptEqual(uri("tcp://h:70")))
    }

    @Test func aPairingLinksPromptNamesTheServerID() {
        let relay = "relay://relay.paseo.test:443/srv_abc?key=daemon-key&ssl=true"
        let prompted = uri(relay).promptingForPassword()
        #expect(prompted == .uri(.init(
            uri: relay, prompt: .init(host: "srv_abc", password: ""))))
    }
}

extension DirectConnectionInput {
    /// Whether two URI inputs carry the same password prompt (the URI text may differ).
    fileprivate func promptEqual(_ other: DirectConnectionInput) -> Bool {
        guard case .uri(let mine) = self, case .uri(let theirs) = other else { return false }
        return mine.prompt == theirs.prompt
    }
}
#endif
