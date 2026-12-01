import Foundation
import PaseoKit
import PaseoProtocol

/// A daemon that only knows terminals: it answers `subscribe_terminal_request` with a slot per
/// terminal and records every message the app sends, so a harness can see what reached the wire.
/// Every other request fails like an unreachable daemon.
final class HarnessTerminalDaemonClient: DaemonClient, @unchecked Sendable {
    struct Unanswered: Error { let request: String }

    let events: AsyncStream<DaemonEvent>
    let states: AsyncStream<ConnectionState>

    private let lock = NSLock()
    private var slotsByTerminal: [String: UInt8] = [:]
    private var subscribeRequests: [SubscribeTerminalRequest] = []
    private var terminalInputs: [TerminalInput] = []

    init() {
        let (events, _) = AsyncStream<DaemonEvent>.makeStream()
        let (states, _) = AsyncStream<ConnectionState>.makeStream()
        self.events = events
        self.states = states
    }

    var subscribes: [SubscribeTerminalRequest] { locked { subscribeRequests } }
    var inputs: [TerminalInput] { locked { terminalInputs } }

    /// The slot the daemon handed out for a terminal, once it has been subscribed.
    func slot(for terminalId: String) -> UInt8? { locked { slotsByTerminal[terminalId] } }

    /// The text of every `input` message sent for `terminalId`, in order.
    func typed(for terminalId: String) -> [String] {
        inputs.compactMap { input in
            guard input.terminalId == terminalId, case .input(let data) = input.message else {
                return nil
            }
            return data
        }
    }

    func send<R: PaseoRequest>(_ request: R, timeout: Duration) async throws -> R.Response {
        guard let subscribe = request as? SubscribeTerminalRequest else {
            throw Unanswered(request: R.type)
        }
        let slot = locked { () -> UInt8 in
            subscribeRequests.append(subscribe)
            if let existing = slotsByTerminal[subscribe.terminalId] { return existing }
            let next = UInt8(slotsByTerminal.count + 1)
            slotsByTerminal[subscribe.terminalId] = next
            return next
        }
        let json: [String: Any] = [
            "terminalId": subscribe.terminalId, "requestId": subscribe.requestId, "slot": Int(slot),
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let response = try JSONDecoder().decode(SubscribeTerminalRequest.Response.self, from: data)
        guard let typed = response as? R.Response else { throw Unanswered(request: R.type) }
        return typed
    }

    func initiate<R: PaseoRequest>(_ request: R, timeout: Duration) async throws -> InitiatedResponse<R> {
        InitiatedResponse(requestId: request.requestId) { try await self.send(request, timeout: timeout) }
    }

    func sendWithoutTimeout<R: PaseoRequest>(_ request: R) async throws -> R.Response {
        try await send(request, timeout: .seconds(3600))
    }

    func send<M: PaseoOutboundMessage>(_ message: M) async throws {
        if let input = message as? TerminalInput { locked { terminalInputs.append(input) } }
    }

    func send(binary: Data) async throws {}

    var canReceiveBinaryFrames: Bool { true }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
