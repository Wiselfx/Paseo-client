#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The ready state: inbound daemon links with their routed sessions, then one row per client,
/// this device first.
struct ConnectedClientList: View {
    let store: ConnectedClientsStore

    var body: some View {
        let rows = ConnectedClientRows(
            orderedSessions: store.orderedSessions, sessions: store.sessions)
        ForEach(rows.inboundHosts) { host in
            ConnectedInboundHostRow(
                host: host, routed: rows.routedByHost[host.sessionId] ?? [])
                .panelRow()
        }
        ForEach(rows.clients) { session in
            ConnectedClientRow(
                session: session, viaHostName: rows.hostName(for: session.viaSessionId))
                .panelRow()
        }
    }
}
#endif
