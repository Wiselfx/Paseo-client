import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// The Tailscale row's derived controls, matching upstream `tailscale-state.test.ts` and
/// `tailscale-hint.test.ts`.
@Suite @MainActor
struct TailscaleStoreTests {
    private func makeStore(
        supportsTailscale: Bool = true
    ) throws -> (TailscaleStore, FakeDaemonClient) {
        let client = FakeDaemonClient()
        let store = TailscaleStore(client: client)
        let features = supportsTailscale ? #"{"tailscale":true}"# : "{}"
        let info = try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(#"{"serverId":"srv_test","features":\#(features)}"#.utf8)
        )
        store.serverInfoChanged(info)
        return (store, client)
    }

    private let on = TailscaleStatus(
        ip: "100.101.102.103", address: "100.101.102.103:6767", state: .on)
    private let unavailable = TailscaleStatus(state: .unavailable)
    private let waiting = TailscaleStatus(address: "100.101.102.103:6767", state: .waiting)

    @Test func capabilityComesFromServerInfo() throws {
        let (store, _) = try makeStore(supportsTailscale: false)
        #expect(!store.supportsTailscale)

        let (supported, _) = try makeStore()
        #expect(supported.supportsTailscale)
    }

    @Test func onShowsTheAddressAndNoRefresh() async throws {
        let (store, client) = try makeStore()
        let status = on
        client.onSend(DaemonGetStatusRequest.self) { request in
            DaemonGetStatusRequest.Response(requestId: request.requestId, tailscale: status)
        }

        await store.pollStatus()

        #expect(store.value == true)
        #expect(store.address == "100.101.102.103:6767")
        #expect(store.showSwitch)
        #expect(!store.showRefresh)
        #expect(!store.switchDisabled)
        #expect(!store.showInstallLink)
        #expect(store.error == nil)
    }

    @Test func unavailableOffersRefreshAndInstallWithADisabledSwitch() async throws {
        let (store, client) = try makeStore()
        let status = unavailable
        client.onSend(DaemonGetStatusRequest.self) { request in
            DaemonGetStatusRequest.Response(requestId: request.requestId, tailscale: status)
        }

        await store.pollStatus()

        #expect(store.value == false)
        #expect(store.showSwitch)
        #expect(store.showRefresh)
        #expect(store.switchDisabled)
        #expect(store.showInstallLink)
        #expect(store.address == nil)
        #expect(store.hint == "Tailscale is not running on this host")
    }

    @Test func waitingReadsAsOnWithRefreshAvailable() async throws {
        let (store, client) = try makeStore()
        let status = waiting
        client.onSend(DaemonGetStatusRequest.self) { request in
            DaemonGetStatusRequest.Response(requestId: request.requestId, tailscale: status)
        }

        await store.pollStatus()

        #expect(store.value == true)
        #expect(store.showRefresh)
        #expect(!store.switchDisabled)
        #expect(store.hint == "Waiting for Tailscale to start on this host")
    }

    @Test func lockedRowsCannotBeChanged() async throws {
        let (store, client) = try makeStore()
        let status = TailscaleStatus(ip: "100.101.102.103", state: .off, lockedBy: .main)
        client.onSend(DaemonGetStatusRequest.self) { request in
            DaemonGetStatusRequest.Response(requestId: request.requestId, tailscale: status)
        }

        await store.pollStatus()

        #expect(store.switchDisabled)
        #expect(store.hint == "Always on, because this host already accepts Tailscale connections")
    }

    @Test func aSocketWinsTheHintEvenWhenLaunchAlsoPinsIt() {
        let status = TailscaleStatus(state: .off, lockedBy: .launch, mainIsSocket: true)
        #expect(status.hint == "Off, because this host listens on a local socket")
    }

    @Test func decodesTheDaemonStatusWireShape() throws {
        let json = #"""
            {"requestId":"r1","serverId":"srv","pid":1,"nodePath":"/bin/node","listen":"127.0.0.1:6767",
             "tailscale":{"ip":"100.101.102.103","address":null,"state":"off","lockedBy":"launch",
             "mainIsSocket":true,"disconnectsCurrentConnection":true}}
            """#
        let response = try JSONDecoder().decode(
            DaemonGetStatusRequest.Response.self, from: Data(json.utf8))

        #expect(response.requestId == "r1")
        #expect(response.tailscale?.state == .off)
        #expect(response.tailscale?.lockedBy == .launch)
        #expect(response.tailscale?.mainIsSocket == true)
        #expect(response.tailscale?.disconnectsCurrentConnection == true)
    }

    @Test func turningOffOverTheSourceConnectionAsksFirst() async throws {
        let (store, client) = try makeStore()
        let status = TailscaleStatus(
            ip: "100.101.102.103", address: "100.101.102.103:6767", state: .on,
            disconnectsCurrentConnection: true)
        client.onSend(DaemonGetStatusRequest.self) { request in
            DaemonGetStatusRequest.Response(requestId: request.requestId, tailscale: status)
        }
        await store.pollStatus()

        client.onSend(DaemonTailscaleSetRequest.self) { request in
            DaemonTailscaleSetRequest.Response(
                requestId: request.requestId, confirmationRequired: true, tailscale: status)
        }

        let asked = await store.setEnabled(false, confirmed: false)
        let sent = try #require(client.requests(DaemonTailscaleSetRequest.self).first)
        #expect(sent.enabled == false)
        #expect(sent.confirmed == false)

        #expect(asked)
        #expect(store.value == true, "the host's answer puts the row back to on")
        #expect(store.address == "100.101.102.103:6767")
    }

    @Test func confirmingAppliesTheChange() async throws {
        let (store, client) = try makeStore()
        let changed = TailscaleStatus(ip: "100.101.102.103", state: .off)
        client.onSend(DaemonTailscaleSetRequest.self) { request in
            DaemonTailscaleSetRequest.Response(
                requestId: request.requestId, confirmationRequired: false, tailscale: changed)
        }

        let asked = await store.setEnabled(false, confirmed: true)
        let sent = try #require(client.requests(DaemonTailscaleSetRequest.self).first)
        #expect(sent.enabled == false)
        #expect(sent.confirmed == true)

        #expect(!asked)
        #expect(store.value == false)
        #expect(store.address == nil)
    }

    @Test func aFailedToggleNamesTheDirection() async throws {
        let (store, client) = try makeStore()
        let status = on
        client.onSend(DaemonGetStatusRequest.self) { request in
            DaemonGetStatusRequest.Response(requestId: request.requestId, tailscale: status)
        }
        await store.pollStatus()
        client.onSend(DaemonTailscaleSetRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler("daemon.tailscale.set.request")
        }

        _ = await store.setEnabled(false, confirmed: false)

        #expect(store.error == .turnOff)
        #expect(store.value == true, "a failed change leaves the host's status in place")
    }

    @Test func aFailedInitialReadShowsRefreshWithoutAnEmptySwitch() async throws {
        let (store, client) = try makeStore()
        client.onSend(DaemonGetStatusRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler("daemon.get_status.request")
        }

        await store.pollStatus()

        #expect(store.error == .status)
        #expect(store.showRefresh)
        #expect(!store.showSwitch)
        #expect(store.value == nil)
    }
}
