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
    /// Answers a queue withdraw; throws to exercise the failure path. Nil leaves it unanswered.
    var onAgentQueueWithdraw:
        (@Sendable (AgentQueueWithdrawRequest) async throws -> AgentQueueWithdrawRequest.Response)?
    /// Answers a queue promote; throws to exercise the failure path. Nil leaves it unanswered.
    var onAgentQueuePromote:
        (@Sendable (AgentQueuePromoteRequest) async throws -> AgentQueuePromoteRequest.Response)?

    private let lock = NSLock()
    private var recorded: [any PaseoRequest] = []
    private var recordedTypes: [String] = []

    /// Every answered or attempted request, in order.
    var requests: [any PaseoRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    /// Every request type this fake has seen, in order. A test can assert that a rejected action
    /// never reached the daemon (`FileExplorerRequest.type` is a file read).
    var requestedTypes: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedTypes
    }

    /// Recording happens through a synchronous helper: `NSLock` is unavailable directly in the
    /// async `send`.
    private func record(_ request: any PaseoRequest) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(request)
    }

    func requests<R: PaseoRequest>(_ type: R.Type) -> [R] {
        requests.compactMap { $0 as? R }
    }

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
        record(request)
        record(R.type)
        if request is AgentQueueSyncRequest, let queue = agentQueue as? R.Response {
            return queue
        }
        if let request = request as? SendAgentMessageRequest, let handler = onSendAgentMessage,
            let typed = handler(request) as? R.Response
        {
            return typed
        }
        if let request = request as? AgentQueueWithdrawRequest,
            let handler = onAgentQueueWithdraw
        {
            let response = try await handler(request)
            guard let typed = response as? R.Response else { throw Unanswered(request: R.type) }
            return typed
        }
        if let request = request as? AgentQueuePromoteRequest,
            let handler = onAgentQueuePromote
        {
            let response = try await handler(request)
            guard let typed = response as? R.Response else { throw Unanswered(request: R.type) }
            return typed
        }
        guard request is FetchAgentTimelineRequest, let typed = page as? R.Response else {
            throw Unanswered(request: R.type)
        }
        return typed
    }

    private func record(_ type: String) {
        lock.lock()
        recordedTypes.append(type)
        lock.unlock()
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
