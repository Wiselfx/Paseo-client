import Foundation
import PaseoProtocol
import Testing

/// `daemon.clients.*` and `hello.clientInfo` wire decoding (upstream 914143e8b0).
@Suite
struct DaemonClientsWireTests {
    private static let snapshot = """
    {"type":"session","message":{"type":"daemon.clients.list.response","payload":{
      "requestId":"r","subscriptionId":"sub_1","sessions":[
        {"sessionId":"s1","principalId":"p1","isCurrentSession":true,"name":"iPhone",
         "platform":"ios","clientType":"mobile","appVersion":"1.2.3","transport":"tailscale",
         "permissions":["daemon.read","workspace.read"],"connectedAt":"2026-12-01T00:00:00.000Z",
         "socketCount":2},
        {"sessionId":"s2","principalId":"p2","isCurrentSession":false,"name":null,
         "platform":"linux","clientType":"cli","appVersion":null,"transport":"via",
         "viaSessionId":"s1","servesHostLink":true,"permissions":["daemon.read","mystery.scope"],
         "connectedAt":"2026-11-30T00:00:00.000Z","socketCount":0}
      ]}}}
    """

    @Test func listResponseDecodesSessions() throws {
        let response = try JSONDecoder().decode(
            SessionPayloadEnvelope<DaemonClientsListRequest.Response>.self,
            from: Data(Self.snapshot.utf8)).payload
        #expect(response.requestId == "r")
        #expect(response.subscriptionId == "sub_1")
        #expect(response.sessions.count == 2)

        let phone = response.sessions[0]
        #expect(phone.sessionId == "s1")
        #expect(phone.isCurrentSession)
        #expect(phone.clientType == .mobile)
        #expect(phone.transport == .tailscale)
        #expect(phone.permissions == [.daemonRead, .workspaceRead])
        #expect(phone.socketCount == 2)

        let daemon = response.sessions[1]
        #expect(daemon.clientType == .cli)
        #expect(daemon.transport == .via)
        #expect(daemon.viaSessionId == "s1")
        #expect(daemon.servesHostLink == true)
        // Unknown permission names are carried through.
        #expect(daemon.permissions.last == .unknown("mystery.scope"))
    }

    @Test func unknownClientTypeAndTransportDoNotThrow() throws {
        let json = """
        {"type":"session","message":{"type":"daemon.clients.changed","payload":{"subscriptionId":"s","sessions":[
          {"sessionId":"x","principalId":"p","isCurrentSession":false,"name":null,"platform":null,
           "clientType":"toaster","appVersion":null,"transport":"telepathy","permissions":[],
           "connectedAt":"2026-12-01T00:00:00.000Z","socketCount":1}]}}}
        """
        let changed = try JSONDecoder().decode(
            SessionPayloadEnvelope<DaemonClientsChanged>.self, from: Data(json.utf8)).payload
        #expect(changed.sessions.first?.clientType == .unknown("toaster"))
        #expect(changed.sessions.first?.transport == .unknown("telepathy"))
    }

    @Test func listRequestEncodesObserve() throws {
        let request = DaemonClientsListRequest(observe: true)
        let value = try JSONDecoder().decode(
            JSONValue.self, from: JSONEncoder().encode(request))
        #expect(value["observe"] == .bool(true))
        #expect(value["includeInternal"] == nil)
    }

    @Test func helloCarriesClientInfoWithTruncatedName() throws {
        let hello = Hello(
            clientId: "c", appVersion: "1.0.0", credential: nil,
            clientInfo: HelloClientInfo(name: String(repeating: "a", count: 300), platform: "ios"))
        let value = try JSONDecoder().decode(
            JSONValue.self, from: JSONEncoder().encode(hello))
        #expect(value["clientInfo"]?["platform"] == .string("ios"))
        let name = try #require(value["clientInfo"]?["name"]?.stringValue)
        #expect(name.count == 128)
    }

    @Test func helloCarriesTheDeviceName() throws {
        let hello = Hello(
            clientId: "c", appVersion: "1.0.0", credential: nil, clientName: "Alex's iPhone")
        let value = try JSONDecoder().decode(
            JSONValue.self, from: JSONEncoder().encode(hello))
        #expect(value["clientInfo"]?["platform"] == .string("ios"))
        #expect(value["clientInfo"]?["name"] == .string("Alex's iPhone"))
    }

    @Test func helloDefaultsToIOSClientInfo() throws {
        let hello = Hello(clientId: "c", appVersion: "1.0.0", credential: nil)
        let value = try JSONDecoder().decode(
            JSONValue.self, from: JSONEncoder().encode(hello))
        #expect(value["clientInfo"]?["platform"] == .string("ios"))
        // Nothing else moved: the hello still names its type, version and capabilities.
        #expect(value["clientType"] == .string("mobile"))
        #expect(value["appVersion"] == .string("1.0.0"))
        #expect(value["capabilities"] != nil)
    }
}
