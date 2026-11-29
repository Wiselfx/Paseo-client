import Foundation
import PaseoKit
import PaseoProtocol
import Testing
@testable import PaseoUI

/// SA48: the host dot's three states are upstream's `components/host-status-dot.tsx` mapping of
/// the runtime status. A reconnect keeps the amber "connecting" state; a refusal is red.
@Test func hostConnectionStatusMapsTheClientStates() throws {
    let info = try JSONDecoder().decode(
        ServerInfo.self, from: Data(#"{"serverId":"srv_test"}"#.utf8))
    #expect(HostConnectionStatus(.connected(info)) == .online)
    #expect(HostConnectionStatus(.connecting) == .connecting)
    #expect(HostConnectionStatus(.reconnecting(attempt: 2, lastError: .timeout)) == .connecting)
    #expect(HostConnectionStatus(.idle) == .connecting)
    #expect(HostConnectionStatus(.failed(.timeout)) == .offline)
}
