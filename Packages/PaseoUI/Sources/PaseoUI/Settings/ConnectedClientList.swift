#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The ready state: inbound daemon links with their routed sessions, then one row per client,
/// this device first.
struct ConnectedClientList: View {
    let store: ConnectedClientsStore

    private var inboundHosts: [DaemonSessionSummary] {
        store.orderedSessions.filter { $0.servesHostLink == true }
    }

    private var clients: [DaemonSessionSummary] {
        let inboundIDs = Set(inboundHosts.map(\.sessionId))
        return store.orderedSessions.filter { session in
            guard session.servesHostLink != true else { return false }
            // A session routed through an inbound host is drawn under that host's row.
            if let via = session.viaSessionId, inboundIDs.contains(via) { return false }
            return true
        }
    }

    /// Routed sessions grouped by the inbound host-link session that carries them.
    private var routedByHost: [String: [DaemonSessionSummary]] {
        var grouped: [String: [DaemonSessionSummary]] = [:]
        for session in store.sessions {
            guard let via = session.viaSessionId else { continue }
            grouped[via, default: []].append(session)
        }
        return grouped
    }

    private func hostName(for sessionId: String?) -> String? {
        guard let sessionId else { return nil }
        return inboundHosts.first { $0.sessionId == sessionId }?.name
    }

    var body: some View {
        ForEach(inboundHosts) { host in
            ConnectedInboundHostRow(
                host: host, routed: routedByHost[host.sessionId] ?? [])
                .panelRow()
        }
        ForEach(clients) { session in
            ConnectedClientRow(session: session, viaHostName: hostName(for: session.viaSessionId))
                .panelRow()
        }
    }
}
#endif
