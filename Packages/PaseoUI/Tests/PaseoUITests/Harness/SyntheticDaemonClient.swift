import Foundation
import PaseoKit
import PaseoProtocol

/// Stands in for the daemon: it answers the timeline fetch with one prepared page and nothing else.
/// Every other request fails the way an unreachable daemon would, which the stores tolerate.
final class SyntheticDaemonClient: DaemonClient, @unchecked Sendable {
    struct Unanswered: Error { let request: String }

    let events: AsyncStream<DaemonEvent>
    let states: AsyncStream<ConnectionState>
    private let page: FetchAgentTimelineRequest.Response
    private let agentQueue: AgentQueueSyncRequest.Response?
    /// Answers a send and lets a test inspect it. Nil leaves sends unanswered, as before.
    var onSendAgentMessage: (@Sendable (SendAgentMessageRequest) -> SendAgentMessageRequest.Response)?

    init(
        page: FetchAgentTimelineRequest.Response,
        agentQueue: AgentQueueSyncRequest.Response? = nil
    ) {
        let (events, _) = AsyncStream<DaemonEvent>.makeStream()
        let (states, _) = AsyncStream<ConnectionState>.makeStream()
        self.events = events
        self.states = states
        self.page = page
        self.agentQueue = agentQueue
    }

    func send<R: PaseoRequest>(_ request: R, timeout: Duration) async throws -> R.Response {
        if request is AgentQueueSyncRequest, let queue = agentQueue as? R.Response {
            return queue
        }
        if let request = request as? SendAgentMessageRequest, let handler = onSendAgentMessage,
            let typed = handler(request) as? R.Response
        {
            return typed
        }
        guard request is FetchAgentTimelineRequest, let typed = page as? R.Response else {
            throw Unanswered(request: R.type)
        }
        return typed
    }

    func initiate<R: PaseoRequest>(_ request: R, timeout: Duration) async throws -> InitiatedResponse<R> {
        InitiatedResponse(requestId: request.requestId) { try await self.send(request, timeout: timeout) }
    }

    func sendWithoutTimeout<R: PaseoRequest>(_ request: R) async throws -> R.Response {
        try await send(request, timeout: .seconds(3600))
    }

    func send<M: PaseoOutboundMessage>(_ message: M) async throws {}

    func send(binary: Data) async throws {}
}
