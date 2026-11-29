#if canImport(UIKit)
import PaseoStore

/// The three states the host row's dot paints, upstream `components/host-status-dot.tsx`:
/// online is green, connecting is amber and everything else is red. Upstream's `error` folds
/// into offline at the dot, and a socket that is retrying is its `connecting` state.
public enum HostConnectionStatus: Sendable, Equatable {
    case online
    case connecting
    case offline

    /// Upstream `runtime/host-runtime.ts` (`buildConnectionStateFromStatus` and
    /// `toSnapshotConnectionPatch`): connected → online; connecting and idle → connecting;
    /// disposed/offline → offline. Our client's own retry loop (`reconnecting`) is the same
    /// moment as upstream's connecting; a refusal (`failed`) is the dot's red.
    public init(_ state: ConnectionState) {
        switch state {
        case .connected: self = .online
        case .connecting, .reconnecting, .idle: self = .connecting
        case .failed: self = .offline
        }
    }

    /// Upstream `common.connectionStatus` (en.ts:76-82). The dot is decorative, so this is the
    /// row's VoiceOver value: the state must not be carried by colour alone.
    public var label: String {
        switch self {
        case .online: "Online"
        case .connecting: "Connecting"
        case .offline: "Offline"
        }
    }
}
#endif
