import Testing
@testable import PaseoUI

/// ST11: the route list's display rules, ported from upstream `hosts/connection-display.ts`
/// (`isTailscaleEndpoint`, `formatConnectionEndpoint`) and the connection-kind titles.
struct HostRouteTests {
    @Test func tailscaleMagicDNSAndAddressesReadAsTailscale() {
        #expect(
            HostSwitchEntry.Route.classifyDirectEndpoint("mac-mini.tail123.ts.net:6767")
                == .tailscale)
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint("devbox.tailnet.ts.net") == .tailscale)
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint("100.64.0.1:6767") == .tailscale)
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint("100.127.255.254:6767") == .tailscale)
        #expect(
            HostSwitchEntry.Route.classifyDirectEndpoint("[fd7a:115c:a1e0::1]:6767") == .tailscale)
    }

    @Test func ordinaryAddressesReadAsDirect() {
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint(".ts.net") == .direct)
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint("100.63.255.255:6767") == .direct)
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint("100.128.0.1:6767") == .direct)
        // Upstream `isTailscaleIpv4` rejects the address unless every octet is 0...255.
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint("100.64.300.1:6767") == .direct)
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint("100.64.1.256:6767") == .direct)
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint("192.168.1.25:6767") == .direct)
        #expect(HostSwitchEntry.Route.classifyDirectEndpoint("relay.paseo.sh:443") == .direct)
        #expect(
            HostSwitchEntry.Route.classifyDirectEndpoint("not-ts.net.example.com:6767") == .direct)
    }

    @Test func standardWebPortsAreDroppedFromTheDisplay() {
        #expect(HostSwitchEntry.Route.displayEndpoint("relay.paseo.sh:443") == "relay.paseo.sh")
        #expect(HostSwitchEntry.Route.displayEndpoint("example.com:80") == "example.com")
        #expect(HostSwitchEntry.Route.displayEndpoint("127.0.0.1:6767") == "127.0.0.1:6767")
    }

    @Test func titlesMatchTheUpstreamStrings() {
        func title(_ kind: HostSwitchEntry.Route.Kind) -> String {
            HostSwitchEntry.Route(id: "x", kind: kind, endpoint: "", isActive: false).title
        }
        #expect(title(.relay) == "Relay")
        #expect(title(.direct) == "Direct")
        #expect(title(.tailscale) == "Tailscale")
    }
}
