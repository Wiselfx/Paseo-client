import Foundation
import PaseoProtocol
import Testing

/// `daemon.update.request` / `daemon.update.progress` / `daemon.get_status.request` wire shapes.
/// Source: `packages/protocol/src/messages.ts:1610-1615, 2141-2144, 5714-5768, 7516-7540`.
@Suite
struct DaemonUpdateWireTests {
    @Test func updateRequestKeepsTheCallersRequestId() throws {
        var request = DaemonUpdateRequest()
        request.requestId = "settings_daemon_update_srv_1"
        let data = try JSONEncoder().encode(SessionRequestEnvelope(request))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let message = try #require(root["message"] as? [String: Any])

        #expect(message["type"] as? String == "daemon.update.request")
        #expect(message["requestId"] as? String == "settings_daemon_update_srv_1")
    }

    @Test func decodesUpdateResponse() throws {
        let data = Data(
            #"{"type":"session","message":{"type":"daemon.update.response","payload":{"requestId":"r1","success":true,"error":null,"previousVersion":"1.0.0","newVersion":"1.1.0"}}}"#
                .utf8)
        let payload = try JSONDecoder().decode(
            SessionPayloadEnvelope<DaemonUpdateRequest.Response>.self, from: data
        ).payload

        #expect(payload.requestId == "r1")
        #expect(payload.success)
        #expect(payload.error == nil)
        #expect(payload.previousVersion == "1.0.0")
        #expect(payload.newVersion == "1.1.0")
    }

    @Test func decodesEveryReportedPhase() throws {
        for phase in ["starting", "downloading", "installing", "complete"] {
            let data = Data(
                #"{"type":"session","message":{"type":"daemon.update.progress","payload":{"requestId":"r1","phase":"\#(phase)"}}}"#
                    .utf8)
            let payload = try JSONDecoder().decode(
                SessionPayloadEnvelope<DaemonUpdateProgress>.self, from: data
            ).payload

            #expect(payload.requestId == "r1")
            #expect(payload.phase.rawValue == phase)
        }
    }

    @Test func statusResponseIgnoresFieldsTheUpdateFlowDoesNotUse() throws {
        let data = Data(
            #"{"type":"session","message":{"type":"daemon.get_status.response","payload":{"requestId":"r1","serverId":"srv_1","version":"1.1.0","pid":4242,"nodePath":"/usr/bin/node","listen":"0.0.0.0:6767","providers":[]}}}"#
                .utf8)
        let payload = try JSONDecoder().decode(
            SessionPayloadEnvelope<DaemonGetStatusRequest.Response>.self, from: data
        ).payload

        #expect(payload.serverId == "srv_1")
        #expect(payload.version == "1.1.0")
        #expect(payload.pid == 4242)
    }

    @Test func versionMismatchNormalizesPrefixesAndMissingValues() {
        #expect(!DaemonUpdateVersion.isMismatch(app: "v1.2.3", daemon: "1.2.3"))
        #expect(!DaemonUpdateVersion.isMismatch(app: " 1.2.3 ", daemon: "V1.2.3"))
        #expect(DaemonUpdateVersion.isMismatch(app: "1.2.3", daemon: "1.3.0"))
        #expect(!DaemonUpdateVersion.isMismatch(app: nil, daemon: "1.2.3"))
        #expect(!DaemonUpdateVersion.isMismatch(app: "1.2.3", daemon: "   "))
    }
}
