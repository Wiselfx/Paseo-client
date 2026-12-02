import PaseoProtocol
import Testing

@testable import PaseoUI

/// The tunnel row's state mapping, copied from upstream's `ServiceTunnelRows`: when it appears,
/// and which short line and actions each tunnel state gets.
struct ScriptTunnelRowStateTests {
    private func script(
        type: WorkspaceScriptType = .service,
        lifecycle: WorkspaceScriptLifecycle = .running,
        port: Int? = 3000,
        tunnel: WorkspaceScriptTunnel? = nil
    ) -> WorkspaceScript {
        WorkspaceScript(
            scriptName: "web", type: type, hostname: "web", port: port, tunnel: tunnel,
            lifecycle: lifecycle)
    }

    private func tunnel(
        state: TunnelExposureState, url: String? = "https://demo.trycloudflare.com",
        stability: TunnelStability? = .ephemeral, error: String? = nil
    ) -> WorkspaceScriptTunnel {
        WorkspaceScriptTunnel(
            exposureId: "service:wks_1:web", providerId: "cloudflared", state: state, url: url,
            stability: stability, detail: nil, error: error)
    }

    @Test func theRowIsHiddenWithoutTheGateOrForSomethingElse() {
        #expect(
            ScriptTunnelRowState.resolve(
                script: script(), supportsTunnels: false, isOpening: false) == nil)
        #expect(
            ScriptTunnelRowState.resolve(
                script: script(type: .script), supportsTunnels: true, isOpening: false) == nil)
        #expect(
            ScriptTunnelRowState.resolve(
                script: script(lifecycle: .stopped), supportsTunnels: true, isOpening: false)
                == nil)
        #expect(
            ScriptTunnelRowState.resolve(
                script: script(port: nil), supportsTunnels: true, isOpening: false) == nil)
    }

    @Test func arunningServiceOffersATunnel() throws {
        let state = try #require(
            ScriptTunnelRowState.resolve(
                script: script(), supportsTunnels: true, isOpening: false))
        #expect(state.kind == .offer)
        #expect(state.label == "Tunnel")
        #expect(!state.showsStop)
        #expect(!state.isEphemeral)
    }

    @Test func openingShowsConnectingWithoutAStopAction() throws {
        let state = try #require(
            ScriptTunnelRowState.resolve(
                script: script(), supportsTunnels: true, isOpening: true))
        #expect(state.kind == .connecting)
        #expect(state.label == "Connecting...")
        #expect(!state.showsStop)
    }

    @Test func everyTunnelStateMapsToItsLine() throws {
        let connecting = try #require(
            state(tunnel(state: .connecting)))
        #expect(connecting.kind == .connecting)
        #expect(connecting.label == "Connecting...")
        #expect(connecting.showsStop)

        let reconnecting = try #require(
            state(tunnel(state: .reconnecting)))
        #expect(reconnecting.kind == .reconnecting)
        #expect(reconnecting.label == "Reconnecting...")
        #expect(reconnecting.showsStop)

        let ready = try #require(
            state(tunnel(state: .ready)))
        #expect(ready.kind == .ready)
        #expect(ready.label == "demo.trycloudflare.com")
        #expect(ready.url == "https://demo.trycloudflare.com")
        #expect(ready.isEphemeral)
        #expect(ready.showsStop)

        let stable = try #require(
            state(tunnel(state: .ready, stability: .stable)))
        #expect(!stable.isEphemeral)

        let failed = try #require(
            state(tunnel(state: .error, url: nil, error: "Provider refused the connection")))
        #expect(failed.kind == .failed)
        #expect(failed.label == "Provider refused the connection")
        #expect(failed.isFailure)
        #expect(failed.showsStop)

        let bareFailure = try #require(
            state(tunnel(state: .error, url: nil)))
        #expect(bareFailure.label == "Tunnel failed.")

        let closed = try #require(
            state(tunnel(state: .closed)))
        #expect(closed.kind == .connecting)
    }

    @Test func aReadyTunnelWithoutAURLStaysConnecting() throws {
        let state = try #require(self.state(tunnel(state: .ready, url: nil)))
        #expect(state.kind == .connecting)
        #expect(state.showsStop)
    }

    @Test func displayURLDropsOnlyTheScheme() {
        #expect(
            ScriptTunnelRowState.displayURL("https://demo.trycloudflare.com")
                == "demo.trycloudflare.com")
        #expect(
            ScriptTunnelRowState.displayURL("http://localhost:3000/path")
                == "localhost:3000/path")
        #expect(ScriptTunnelRowState.displayURL("demo.trycloudflare.com") == "demo.trycloudflare.com")
    }

    // MARK: Links

    @Test func aHostWithoutProxyURLsShowsOnlyTheDirectAddress() {
        let targets = ScriptURLTarget.targets(
            for: script(port: 3000))
        #expect(targets.map(\.kind) == ["direct"])
        #expect(targets.first?.url == "http://localhost:3000")
        #expect(targets.first?.hostLabel == "localhost:3000")
        #expect(ScriptURLTarget.local(for: script(port: 3000))?.url == "http://localhost:3000")
    }

    @Test func aLegacyHostKeepsItsProxyTargets() {
        let legacy = WorkspaceScript(
            scriptName: "web", type: .service, hostname: "web", port: 3000,
            localProxyUrl: "http://web.paseo.localhost",
            publicProxyUrl: "https://public.example.test", lifecycle: .running)
        let kinds = ScriptURLTarget.targets(for: legacy).map(\.kind)
        #expect(kinds == ["public", "paseo", "direct"])
        #expect(ScriptURLTarget.local(for: legacy)?.url == "http://localhost:3000")
    }

    private func state(_ tunnel: WorkspaceScriptTunnel) -> ScriptTunnelRowState? {
        ScriptTunnelRowState.resolve(
            script: script(tunnel: tunnel), supportsTunnels: true, isOpening: false)
    }
}
