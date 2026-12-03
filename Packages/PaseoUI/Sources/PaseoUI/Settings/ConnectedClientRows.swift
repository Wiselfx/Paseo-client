#if canImport(UIKit)
import PaseoStore

/// The ready state's rows, derived once per update. `orderedSessions` is a computed property
/// that partitions the whole list; reading it from each derived property made the card walk the
/// clients three times per body evaluation.
struct ConnectedClientRows {
    /// Inbound links, this device first, in the daemon's order.
    let inboundHosts: [DaemonSessionSummary]
    /// The remaining clients, this device first, in the daemon's order.
    let clients: [DaemonSessionSummary]
    /// Sessions routed through an inbound host-link session, keyed by that session's id.
    let routedByHost: [String: [DaemonSessionSummary]]
    private let hostNamesByID: [String: String]

    init(orderedSessions: [DaemonSessionSummary], sessions: [DaemonSessionSummary]) {
        let inbound = orderedSessions.filter { $0.servesHostLink == true }
        let inboundIDs = Set(inbound.map(\.sessionId))
        inboundHosts = inbound
        clients = orderedSessions.filter { session in
            guard session.servesHostLink != true else { return false }
            // A session routed through an inbound host is drawn under that host's row.
            if let via = session.viaSessionId, inboundIDs.contains(via) { return false }
            return true
        }
        var grouped: [String: [DaemonSessionSummary]] = [:]
        for session in sessions {
            guard let via = session.viaSessionId else { continue }
            grouped[via, default: []].append(session)
        }
        routedByHost = grouped
        hostNamesByID = Dictionary(
            inbound.compactMap { session in
                session.name.map { (session.sessionId, $0) }
            },
            uniquingKeysWith: { first, _ in first })
    }

    func hostName(for sessionId: String?) -> String? {
        guard let sessionId else { return nil }
        return hostNamesByID[sessionId]
    }
}
#endif
