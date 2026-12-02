import Foundation
import Observation
import PaseoKit

/// The live connection state, shared by stores that read from the host on demand.
///
/// A store given a gate waits while the host is connecting or reconnecting instead of failing a
/// request with `.disconnected`, and reloads a failed read once the host comes back. Views key
/// their load task on `connectedGeneration`, so an open page retries by itself after a reconnect.
/// HostSession owns one gate and updates it on every state change.
@MainActor @Observable
public final class ConnectionGate {
    public private(set) var state: ConnectionState = .idle
    /// Bumped on every transition into `.connected`.
    public private(set) var connectedGeneration = 0

    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    public init() {}

    public var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    /// The host gave up or refused us. A foreground retry can still bring it back, but a read
    /// started now reports the failure rather than waiting for a connection that may not come.
    public var isUnavailable: Bool {
        if case .failed = state { return true }
        return false
    }

    internal func update(_ newState: ConnectionState) {
        state = newState
        switch newState {
        case .connected:
            connectedGeneration &+= 1
            resumeWaiters()
        case .failed:
            resumeWaiters()
        case .idle, .connecting, .reconnecting:
            break
        }
    }

    /// Suspends while the host is connecting or reconnecting, and returns once it is connected.
    /// Throws the connection error once the host has given up, and `CancellationError` when the
    /// caller is cancelled. No request may be sent before this returns.
    public func waitUntilConnected() async throws {
        while true {
            switch state {
            case .connected:
                return
            case .failed(let error):
                throw error
            case .idle, .connecting, .reconnecting:
                let id = UUID()
                await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        if isConnected {
                            continuation.resume()
                        } else if isUnavailable {
                            continuation.resume()
                        } else {
                            waiters[id] = continuation
                        }
                    }
                } onCancel: {
                    Task { @MainActor [weak self] in self?.resumeWaiter(id) }
                }
                if Task.isCancelled { throw CancellationError() }
            }
        }
    }

    private func resumeWaiter(_ id: UUID) {
        waiters.removeValue(forKey: id)?.resume()
    }

    private func resumeWaiters() {
        let pending = Array(waiters.values)
        waiters.removeAll()
        for continuation in pending { continuation.resume() }
    }
}
