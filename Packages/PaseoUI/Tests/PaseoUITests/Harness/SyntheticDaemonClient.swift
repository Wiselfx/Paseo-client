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
    private let lock = NSLock()
    private var recordedTypes: [String] = []

    /// Every request type this fake has seen, in order. A test can assert that a rejected action
    /// never reached the daemon (`FileExplorerRequest.type` is a file read).
    var requestedTypes: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedTypes
    }

    init(page: FetchAgentTimelineRequest.Response) {
        let (events, _) = AsyncStream<DaemonEvent>.makeStream()
        let (states, _) = AsyncStream<ConnectionState>.makeStream()
        self.events = events
        self.states = states
        self.page = page
    }

    func send<R: PaseoRequest>(_ request: R, timeout: Duration) async throws -> R.Response {
        record(R.type)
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
