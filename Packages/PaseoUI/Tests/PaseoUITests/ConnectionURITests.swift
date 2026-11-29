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
}
#endif
