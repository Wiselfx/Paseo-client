import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

/// The daemon refuses a request with `rpc_error` instead of a `*_response` (for example when the
/// session has no `tunnel.manage` permission). The frame carries the requestId, so it must settle
/// the waiting request with the host's own sentence instead of leaving it to time out.
@Suite struct RPCErrorRoutingTests {
    @Test func rpcErrorSettlesTheRequestWithTheHostsText() async throws {
        let factory = FakeTransportFactory()
        let connection = makeConnection(factory: factory)
        let connectTask = Task { try await connection.connect() }
        try await waitUntil { factory.count == 1 && factory.transports[0].outbound.count >= 1 }
        let transport = try #require(factory.transports.first)
        transport.push(text: try fixtureText("server_info"))
        _ = try await awaitValue(connectTask)

        let eventLog = EventLog()
        let eventTask = eventLog.start(connection.events)

        let sendTask = Task {
            try await connection.send(
                OpenWorkspaceScriptTunnelRequest(
                    workspaceId: "wks_1", scriptName: "web", providerId: "cloudflared"),
                timeout: .seconds(5))
        }
        try await waitUntil {
            outboundRequestId(ofType: OpenWorkspaceScriptTunnelRequest.type, in: transport) != nil
        }
        let requestId = try #require(
            outboundRequestId(ofType: OpenWorkspaceScriptTunnelRequest.type, in: transport))

        transport.push(
            text: #"{"type":"session","message":{"type":"rpc_error","payload":{"requestId":"\#(requestId)","requestType":"workspace.script.tunnel.open.request","error":"Session is not authorized for workspace.script.tunnel.open.request","code":"unauthorized"}}}"#
        )

        do {
            _ = try await awaitValue(sendTask)
            Issue.record("send() should have failed")
        } catch let error as ConnectionError {
            #expect(
                error
                    == .rpcError(
                        code: "unauthorized",
                        message:
                            "Session is not authorized for workspace.script.tunnel.open.request"))
            #expect(
                error.errorDescription
                    == "Session is not authorized for workspace.script.tunnel.open.request")
        }

        // The refusal is a response, not an event for the stores to see.
        #expect(eventLog.events.isEmpty)
        eventTask.cancel()
        connection.disconnect()
    }
}
