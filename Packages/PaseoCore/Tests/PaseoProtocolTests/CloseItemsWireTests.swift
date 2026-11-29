import Foundation
import PaseoProtocol
import Testing

/// SA35: `close_items_request` / `close_items_response` (upstream
/// `CloseItemsRequestMessageSchema` / `CloseItemsResponseSchema`, messages.ts; the server's
/// `handleCloseItemsRequest`).
@Suite
struct CloseItemsWireTests {
    private func messageJSON<R: PaseoRequest>(_ request: R) throws -> [String: Any] {
        let data = try JSONEncoder().encode(SessionRequestEnvelope(request))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(root["message"] as? [String: Any])
    }

    @Test func requestCarriesBothIdLists() throws {
        let message = try messageJSON(
            CloseItemsRequest(agentIds: ["agent-1"], terminalIds: ["term-1", "term-2"]))
        #expect(message["type"] as? String == "close_items_request")
        #expect(message["agentIds"] as? [String] == ["agent-1"])
        #expect(message["terminalIds"] as? [String] == ["term-1", "term-2"])
        #expect(CloseItemsRequest.responseType == "close_items_response")
    }

    @Test func omittedListsEncodeAsEmptyArrays() throws {
        let message = try messageJSON(CloseItemsRequest(terminalIds: ["term-1"]))
        #expect(message["agentIds"] as? [String] == [])
    }

    @Test func requestIdTravelsOnTheWire() throws {
        var request = CloseItemsRequest(terminalIds: ["term-1"])
        request.requestId = "req-9"
        #expect(try messageJSON(request)["requestId"] as? String == "req-9")
    }

    @Test func responseDecodesPartialResults() throws {
        let json = """
            {"agents":[{"agentId":"agent-1","archivedAt":"2026-04-01T00:00:00.000Z"}],
             "terminals":[{"terminalId":"term-1","success":true},
                          {"terminalId":"term-2","success":false}],
             "requestId":"req-9"}
            """
        let response = try JSONDecoder().decode(
            SessionPayloadEnvelope<CloseItemsRequest.Response>.self,
            from: Data(
                #"{"type":"session","message":{"type":"close_items_response","payload":\#(json)}}"#
                    .utf8)
        ).payload
        #expect(response.requestId == "req-9")
        #expect(response.agents.count == 1)
        #expect(response.agents.first?.agentId == "agent-1")
        #expect(response.agents.first?.archivedAt == "2026-04-01T00:00:00.000Z")
        #expect(response.terminals.filter(\.success).map(\.terminalId) == ["term-1"])
        #expect(response.terminals.count == 2)
    }
}
