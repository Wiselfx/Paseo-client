import Foundation
import PaseoProtocol
import Testing

/// Wire coverage for the Files filter's name search: the request envelope the daemon expects and
/// the entry shape it answers with (messages.ts `DirectorySuggestionsRequestSchema`,
/// `DirectorySuggestionsResponseSchema`).
@Suite struct DirectorySuggestionsWireTests {
    private func messageJSON<R: PaseoRequest>(_ request: R) throws -> [String: Any] {
        let data = try JSONEncoder().encode(SessionRequestEnvelope(request))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["type"] as? String == "session")
        return try #require(root["message"] as? [String: Any])
    }

    @Test func requestEncodesTheSearchScope() throws {
        let message = try messageJSON(
            DirectorySuggestionsRequest(
                cwd: "/tmp/fixture-sandbox", query: "report", includeFiles: true,
                includeDirectories: true, limit: 100))
        #expect(message["type"] as? String == "directory_suggestions_request")
        #expect(message["cwd"] as? String == "/tmp/fixture-sandbox")
        #expect(message["query"] as? String == "report")
        #expect(message["includeFiles"] as? Bool == true)
        #expect(message["includeDirectories"] as? Bool == true)
        #expect(message["limit"] as? Int == 100)
        // Fuzzy is the daemon's default; the filter leaves it off the wire.
        #expect(message["matchMode"] == nil)
    }

    @Test func responseDecodesFilesAndDirectories() throws {
        let json = """
            {"type":"session","message":{"type":"directory_suggestions_response","payload":{
              "directories":["data/nested"],
              "entries":[
                {"path":"data/nested/report.csv","kind":"file"},
                {"path":"data/nested","kind":"directory"}
              ],
              "error":null,
              "requestId":"r"}}}
            """
        let response = try JSONDecoder().decode(
            SessionPayloadEnvelope<DirectorySuggestionsRequest.Response>.self,
            from: Data(json.utf8)).payload
        #expect(response.requestId == "r")
        #expect(response.directories == ["data/nested"])
        #expect(response.error == nil)
        #expect(
            response.entries == [
                .init(path: "data/nested/report.csv", kind: .file),
                .init(path: "data/nested", kind: .directory),
            ])
    }

    @Test func anOlderDaemonWithoutEntriesStillDecodes() throws {
        let json = """
            {"type":"session","message":{"type":"directory_suggestions_response","payload":{
              "directories":[],"error":"Host disconnected","requestId":"r"}}}
            """
        let response = try JSONDecoder().decode(
            SessionPayloadEnvelope<DirectorySuggestionsRequest.Response>.self,
            from: Data(json.utf8)).payload
        #expect(response.entries.isEmpty)
        #expect(response.error == "Host disconnected")
    }
}
