import Foundation
import PaseoFixtures
import PaseoProtocol
import Testing

/// The tunnel provider list, a script's tunnel state, and the daemon-owned open/close RPCs.
/// Source: packages/protocol/src/tunnels.ts and messages.ts.
@Suite struct TunnelsWireTests {
    let decoder = JSONDecoder()

    private func payload<P: Decodable & Sendable>(
        _ type: P.Type, _ name: String
    ) throws -> P {
        try decoder.decode(
            SessionPayloadEnvelope<P>.self, from: Fixture.data(name, in: "tunnels")
        ).payload
    }

    // MARK: Provider list

    @Test func providerListDecodesBothAvailabilityVariants() throws {
        let response = try payload(
            TunnelProvidersListResponse.self, "tunnel_providers_list_response")
        #expect(response.requestId == "tunnel-providers-1")
        #expect(response.providers.map(\.id) == ["cloudflared", "ngrok", "tailscale"])

        let available = try #require(response.providers.first)
        #expect(available.label == "Cloudflare Tunnel")
        #expect(available.description == "A public HTTPS link")
        #expect(available.docsUrl != nil)
        guard case .available(let detail) = available.availability else {
            Issue.record("expected an available provider")
            return
        }
        #expect(detail == "cloudflared 2026.11 installed")

        let unavailable = response.providers[1]
        guard case .unavailable(let reason, let installURL, let fixHint) = unavailable.availability
        else {
            Issue.record("expected an unavailable provider")
            return
        }
        #expect(reason == "ngrok is not installed")
        #expect(installURL == "https://ngrok.com/download")
        #expect(fixHint == "Install ngrok and restart Paseo.")
        #expect(unavailable.availability.isAvailable == false)

        guard case .available(let noDetail) = response.providers[2].availability else {
            Issue.record("expected a bare available provider")
            return
        }
        #expect(noDetail == nil)
    }

    @Test func unknownAvailabilityStatusIsTolerated() throws {
        let json = """
            {
              "requestId": "r",
              "providers": [
                {
                  "id": "future",
                  "pluginId": "builtin.tunnels",
                  "label": "Future provider",
                  "availability": { "status": "misconfigured" }
                }
              ]
            }
            """
        let response = try decoder.decode(
            TunnelProvidersListResponse.self, from: Data(json.utf8))
        #expect(response.providers.count == 1)
        guard case .unknown(let status) = response.providers[0].availability else {
            Issue.record("expected the unknown availability to be preserved")
            return
        }
        #expect(status == "misconfigured")
        #expect(response.providers[0].availability.isAvailable == false)
    }

    // MARK: Script tunnel

    @Test func scriptTunnelDecodesEveryStateAndNullFields() throws {
        let states: [(String, TunnelExposureState)] = [
            ("connecting", .connecting),
            ("ready", .ready),
            ("reconnecting", .reconnecting),
            ("error", .error),
            ("closed", .closed),
        ]
        for (wire, expected) in states {
            let script = try decodeScript(
                tunnel: """
                    {"exposureId":"service:wks_1:web","providerId":"cloudflared",
                     "state":"\(wire)","url":null,"stability":null,
                     "detail":null,"error":null}
                    """)
            let tunnel = try #require(script.tunnel)
            #expect(tunnel.state == expected)
            #expect(tunnel.url == nil)
            #expect(tunnel.stability == nil)
            #expect(tunnel.detail == nil)
            #expect(tunnel.error == nil)
            #expect(tunnel.exposureId == "service:wks_1:web")
        }

        let future = try decodeScript(
            tunnel: """
                {"exposureId":"service:wks_1:web","providerId":"cloudflared",
                 "state":"paused","url":null,"stability":null,"detail":null,"error":null}
                """)
        #expect(future.tunnel?.state == .unknown("paused"))
    }

    @Test func scriptTunnelKeepsReadyFields() throws {
        let scripts = try payload(
            WorkspaceScriptOperation.self, "workspace_script_list_with_tunnel_response"
        ).scripts ?? []
        let ready = try #require(scripts.first)
        #expect(ready.tunnel?.state == .ready)
        #expect(ready.tunnel?.url == "https://demo.trycloudflare.com")
        #expect(ready.tunnel?.stability == .ephemeral)
        #expect(ready.tunnel?.error == nil)

        let legacy = scripts[1]
        #expect(legacy.tunnel == nil)
    }

    @Test func absentAndNullTunnelStayNil() throws {
        let absent = try decodeScript(tunnel: nil)
        #expect(absent.tunnel == nil)
        let explicitNull = try decodeScript(tunnel: "null")
        #expect(explicitNull.tunnel == nil)
    }

    // MARK: Requests

    @Test func openRequestEncodesWorkspaceScriptAndProvider() throws {
        let request = OpenWorkspaceScriptTunnelRequest(
            workspaceId: "wks_1", scriptName: "web", providerId: "cloudflared")
        let message = try encodedMessage(request)
        #expect(message["type"] as? String == "workspace.script.tunnel.open.request")
        #expect(message["workspaceId"] as? String == "wks_1")
        #expect(message["scriptName"] as? String == "web")
        #expect(message["providerId"] as? String == "cloudflared")
        #expect(message["requestId"] != nil)
        #expect(OpenWorkspaceScriptTunnelRequest.responseType
            == "workspace.script.tunnel.open.response")
    }

    @Test func closeRequestNamesOnlyTheScript() throws {
        let request = CloseWorkspaceScriptTunnelRequest(
            workspaceId: "wks_1", scriptName: "web")
        let message = try encodedMessage(request)
        #expect(message["type"] as? String == "workspace.script.tunnel.close.request")
        #expect(message["workspaceId"] as? String == "wks_1")
        #expect(message["scriptName"] as? String == "web")
        #expect(message["providerId"] == nil)
        #expect(CloseWorkspaceScriptTunnelRequest.responseType
            == "workspace.script.tunnel.close.response")
    }

    @Test func operationResponsesCarryTheHostError() throws {
        let open = try payload(
            WorkspaceScriptOperation.self, "workspace_script_tunnel_open_response")
        #expect(open.scriptName == "web")
        #expect(open.error == "Missing permission: tunnel.manage")

        let close = try payload(
            WorkspaceScriptOperation.self, "workspace_script_tunnel_close_response")
        #expect(close.scriptName == "web")
        #expect(close.error == nil)
    }

    // MARK: Helpers

    private func decodeScript(tunnel: String?) throws -> WorkspaceScript {
        let tunnelField = tunnel.map { ",\"tunnel\":\($0)" } ?? ""
        let json = """
            {
              "scriptName": "web",
              "type": "service",
              "hostname": "web",
              "port": 3000,
              "proxyUrl": null,
              "lifecycle": "running",
              "health": "healthy",
              "exitCode": null,
              "terminalId": "term-1"\(tunnelField)
            }
            """
        return try decoder.decode(WorkspaceScript.self, from: Data(json.utf8))
    }

    private func encodedMessage<R: PaseoRequest>(_ request: R) throws -> [String: Any] {
        let data = try JSONEncoder().encode(SessionRequestEnvelope(request))
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return object["message"] as? [String: Any] ?? [:]
    }
}
