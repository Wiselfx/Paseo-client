import Foundation
import PaseoKit
import PaseoProtocol
import QuartzCore

/// A daemon for the performance baseline: it answers the directory, workspace and timeline
/// requests the stores make on startup, can push live `agent_update` and `agent_stream` events,
/// and records when each conversation's timeline was requested. Every other request fails the way
/// an unreachable daemon would, which the stores tolerate.
///
/// This is an in-process scripted stand-in, not the owner's daemon: terminal echo back from the
/// PTY, workspace image bytes and the real WebSocket decode are not exercised, so the cold-launch
/// and terminal journey numbers move once a real host is attached. The other journeys measure view
/// and store work that does not depend on the wire.
final class PerfDaemonClient: DaemonClient, @unchecked Sendable {
    struct Unanswered: Error { let request: String }

    let events: AsyncStream<DaemonEvent>
    let states: AsyncStream<ConnectionState>
    private let eventContinuation: AsyncStream<DaemonEvent>.Continuation
    private let stateContinuation: AsyncStream<ConnectionState>.Continuation

    private let agentsResponse: FetchAgentsRequest.Response
    private let projectsResponse: ProjectListRequest.Response
    private let workspacesResponse: FetchWorkspacesRequest.Response
    private let pages: [String: FetchAgentTimelineRequest.Response]
    /// Page JSON decoded inside the request, so a journey's open time includes the wire decode.
    private let pageData: [String: Data]

    private let lock = NSLock()
    private var requestTypes: [String] = []
    private var timelineRequestTimes: [String: [CFTimeInterval]] = [:]

    init(
        agents: FetchAgentsRequest.Response,
        projects: ProjectListRequest.Response,
        workspaces: FetchWorkspacesRequest.Response,
        pages: [String: FetchAgentTimelineRequest.Response] = [:],
        pageData: [String: Data] = [:]
    ) {
        self.agentsResponse = agents
        self.projectsResponse = projects
        self.workspacesResponse = workspaces
        self.pages = pages
        self.pageData = pageData
        let (events, eventContinuation) = AsyncStream<DaemonEvent>.makeStream(
            bufferingPolicy: .unbounded)
        let (states, stateContinuation) = AsyncStream<ConnectionState>.makeStream(
            bufferingPolicy: .unbounded)
        self.events = events
        self.states = states
        self.eventContinuation = eventContinuation
        self.stateContinuation = stateContinuation
    }

    /// The request types the stores sent, in order (for the report's notes).
    var sentRequestTypes: [String] { locked { requestTypes } }

    /// When each agent's timeline was first requested, relative to `CACurrentMediaTime()`.
    func firstTimelineRequest(_ agentId: String) -> CFTimeInterval? {
        locked { timelineRequestTimes[agentId]?.first }
    }

    func push(_ state: ConnectionState) {
        stateContinuation.yield(state)
    }

    func pushEvent(_ event: DaemonEvent) {
        eventContinuation.yield(event)
    }

    func send<R: PaseoRequest>(_ request: R, timeout: Duration) async throws -> R.Response {
        locked { requestTypes.append(R.type) }
        if request is FetchAgentsRequest {
            return try cast(agentsResponse, requestType: R.self)
        }
        if request is ProjectListRequest {
            return try cast(projectsResponse, requestType: R.self)
        }
        if request is FetchWorkspacesRequest {
            return try cast(workspacesResponse, requestType: R.self)
        }
        if let subscription = request as? SetAgentTimelineSubscriptionRequest {
            return try cast(
                try PerfFixtures.subscriptionResponse(agentIds: subscription.agentIds),
                requestType: R.self)
        }
        if let timeline = request as? FetchAgentTimelineRequest {
            locked {
                timelineRequestTimes[timeline.agentId, default: []].append(CACurrentMediaTime())
            }
            if timeline.direction.rawValue == "tail", let data = pageData[timeline.agentId] {
                let decoded = try JSONDecoder().decode(
                    FetchAgentTimelineRequest.Response.self, from: data)
                return try cast(decoded, requestType: R.self)
            }
            if timeline.direction.rawValue == "tail", let page = pages[timeline.agentId] {
                return try cast(page, requestType: R.self)
            }
            return try cast(
                try PerfFixtures.emptyTimeline(agentId: timeline.agentId, direction: timeline.direction),
                requestType: R.self)
        }
        throw Unanswered(request: R.type)
    }

    private func cast<R: PaseoRequest>(_ response: Any, requestType: R.Type) throws -> R.Response {
        guard let typed = response as? R.Response else {
            throw Unanswered(request: R.type)
        }
        return typed
    }

    func initiate<R: PaseoRequest>(
        _ request: R, timeout: Duration
    ) async throws -> InitiatedResponse<R> {
        InitiatedResponse(requestId: request.requestId) {
            try await self.send(request, timeout: timeout)
        }
    }

    func sendWithoutTimeout<R: PaseoRequest>(_ request: R) async throws -> R.Response {
        try await send(request, timeout: .seconds(3600))
    }

    func send<M: PaseoOutboundMessage>(_ message: M) async throws {}

    func send(binary: Data) async throws {}

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
