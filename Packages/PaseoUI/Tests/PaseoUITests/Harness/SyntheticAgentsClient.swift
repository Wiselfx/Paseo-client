import Foundation
import PaseoKit
import PaseoProtocol

/// One synthetic daemon that answers the agent directory and nothing else. It is enough to start
/// a real `HostSession` (agents are fetched on start and on resync) and to drive the fleet.
final class SyntheticAgentsClient: DaemonClient, @unchecked Sendable {
    struct Unanswered: Error { let request: String }

    let events: AsyncStream<DaemonEvent>
    let states: AsyncStream<ConnectionState>
    private let eventContinuation: AsyncStream<DaemonEvent>.Continuation
    private let stateContinuation: AsyncStream<ConnectionState>.Continuation
    private let response: FetchAgentsRequest.Response

    private let lock = NSLock()
    private var fetchCount = 0
    private var timelineRequests: [String] = []

    init(agents: FetchAgentsRequest.Response) {
        self.response = agents
        let (events, eventContinuation) = AsyncStream<DaemonEvent>.makeStream(
            bufferingPolicy: .unbounded)
        let (states, stateContinuation) = AsyncStream<ConnectionState>.makeStream(
            bufferingPolicy: .unbounded)
        self.events = events
        self.states = states
        self.eventContinuation = eventContinuation
        self.stateContinuation = stateContinuation
    }

    var agentFetchCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return fetchCount
    }

    /// Every agent id whose timeline was requested, in order. The shell opens a conversation by
    /// requesting its timeline, so this proves which host's agent the shell is showing.
    var requestedAgentIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return timelineRequests
    }

    /// `send` is async, where `NSLock.lock()` is unavailable directly; the counters are updated
    /// through synchronous helpers.
    private func recordFetch() {
        lock.lock()
        fetchCount += 1
        lock.unlock()
    }

    private func recordTimelineRequest(_ agentID: String) {
        lock.lock()
        timelineRequests.append(agentID)
        lock.unlock()
    }

    func push(_ state: ConnectionState) {
        stateContinuation.yield(state)
    }

    func send<R: PaseoRequest>(_ request: R, timeout: Duration) async throws -> R.Response {
        if request is FetchAgentsRequest, let typed = response as? R.Response {
            recordFetch()
            return typed
        }
        if let timeline = request as? FetchAgentTimelineRequest,
            let typed = try SyntheticAgents.emptyTimeline(agentId: timeline.agentId)
                as? R.Response
        {
            recordTimelineRequest(timeline.agentId)
            return typed
        }
        throw Unanswered(request: R.type)
    }

    func initiate<R: PaseoRequest>(
        _ request: R, timeout: Duration
    ) async throws -> InitiatedResponse<R> {
        InitiatedResponse(requestId: request.requestId) {
            try await self.send(request, timeout: timeout)
        }
    }

    /// The synthetic daemon never stalls, so there is nothing to wait out; a long deadline keeps
    /// the "no client-side timeout" contract without a separate path.
    func sendWithoutTimeout<R: PaseoRequest>(_ request: R) async throws -> R.Response {
        try await send(request, timeout: .seconds(3600))
    }

    func send<M: PaseoOutboundMessage>(_ message: M) async throws {}
    func send(binary: Data) async throws {}
}

/// Builds an agent-directory response without the captured-daemon fixtures (PaseoUI's test
/// target does not depend on PaseoFixtures).
enum SyntheticAgents {
    static func response(host: String, count: Int, base: Date = Date()) throws
        -> FetchAgentsRequest.Response
    {
        var entries: [[String: Any]] = []
        for index in 0..<count {
            let updated = base.addingTimeInterval(Double(count - index))
            entries.append([
                "agent": [
                    "id": "\(host)-\(index)",
                    "provider": "claude",
                    "cwd": "/repo/\(host)",
                    "title": "\(host) agent \(index)",
                    "status": index % 5 == 0 ? "running" : "idle",
                    "createdAt": "2026-01-01T00:00:00.000Z",
                    "updatedAt": iso(updated),
                    "availableModes": [Any](),
                    "pendingPermissions": [Any](),
                ]
            ])
        }
        let object: [String: Any] = ["requestId": "req", "entries": entries]
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(FetchAgentsRequest.Response.self, from: data)
    }

    /// An empty timeline page, enough for `ConversationStore.load()` to become ready.
    static func emptyTimeline(agentId: String) throws -> FetchAgentTimelineRequest.Response {
        let object: [String: Any] = [
            "requestId": "req",
            "agentId": agentId,
            "direction": "tail",
            "epoch": "1",
            "reset": false,
            "staleCursor": false,
            "gap": false,
            "window": ["minSeq": 0, "maxSeq": 0, "nextSeq": 1],
            "hasOlder": false,
            "hasNewer": false,
            "entries": [Any](),
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(FetchAgentTimelineRequest.Response.self, from: data)
    }

    static func serverInfo(serverID: String) throws -> ServerInfo {
        let data = try JSONSerialization.data(withJSONObject: ["serverId": serverID])
        return try JSONDecoder().decode(ServerInfo.self, from: data)
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
