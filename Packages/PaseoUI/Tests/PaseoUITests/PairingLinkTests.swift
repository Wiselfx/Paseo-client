#if canImport(UIKit)
import Testing

@testable import PaseoUI

/// The scanner and the paste sheet share one acceptance rule. A stray QR must not stop the
/// camera, so a payload that fails this rule is ignored rather than accepted.
struct PairingLinkTests {
    @Test func acceptsRelayURILinks() {
        #expect(PairingLink.looksValid("relay://relay.example.test:443/abc"))
    }

    @Test func acceptsOfferAndConnectFragments() {
        #expect(PairingLink.looksValid("https://paseo.sh/#offer=abc"))
        #expect(PairingLink.looksValid("https://paseo.sh/#connect=abc"))
    }

    @Test func rejectsStrayCodes() {
        #expect(!PairingLink.looksValid("WIFI:S:Home;T:WPA;P:secret;;"))
        #expect(!PairingLink.looksValid("https://example.com/article"))
        #expect(!PairingLink.looksValid(""))
    }
}
#endif
