#if canImport(UIKit)
import PaseoProtocol
import PaseoStore

/// The tunnel line a running service adds under its local address, and the actions it carries.
///
/// Upstream `ServiceTunnelRows` (`workspace-scripts-button.tsx`) draws one host row per tunnel
/// state: a "Tunnel ›" offer, a quiet status while connecting/reconnecting, a ready host row with
/// Open / Copy / Stop, and a destructive failure row with Stop. This value keeps that mapping
/// testable without a view.
struct ScriptTunnelRowState: Equatable {
    enum Kind: Equatable {
        case offer
        case connecting
        case reconnecting
        case ready
        case failed
    }

    let kind: Kind
    /// The row's one short line: "Tunnel", "Connecting...", "Reconnecting...", a host name, or
    /// the host's error text.
    let label: String
    let providerId: String?
    let url: String?
    let isEphemeral: Bool
    let showsStop: Bool

    var isFailure: Bool { kind == .failed }

    /// Nil when the service cannot have a tunnel row: no feature gate, not a running service, or
    /// no port to expose.
    static func resolve(
        script: WorkspaceScript, supportsTunnels: Bool, isOpening: Bool
    ) -> ScriptTunnelRowState? {
        guard supportsTunnels, script.type == .service, script.lifecycle == .running,
            script.port != nil
        else { return nil }

        if let tunnel = script.tunnel {
            switch tunnel.state {
            case .ready:
                guard let url = tunnel.url, !url.isEmpty else {
                    return status(.connecting, label: "Connecting...", providerId: tunnel.providerId)
                }
                return ScriptTunnelRowState(
                    kind: .ready, label: displayURL(url), providerId: tunnel.providerId, url: url,
                    isEphemeral: tunnel.stability == .ephemeral, showsStop: true)
            case .reconnecting:
                return status(
                    .reconnecting, label: "Reconnecting...", providerId: tunnel.providerId)
            case .error:
                return ScriptTunnelRowState(
                    kind: .failed, label: tunnel.error ?? "Tunnel failed.",
                    providerId: tunnel.providerId, url: nil, isEphemeral: false, showsStop: true)
            case .connecting, .closed, .unknown:
                return status(.connecting, label: "Connecting...", providerId: tunnel.providerId)
            }
        }

        if isOpening {
            // The daemon has not answered yet, so there is no tunnel to stop.
            return ScriptTunnelRowState(
                kind: .connecting, label: "Connecting...", providerId: nil, url: nil,
                isEphemeral: false, showsStop: false)
        }
        return ScriptTunnelRowState(
            kind: .offer, label: "Tunnel", providerId: nil, url: nil, isEphemeral: false,
            showsStop: false)
    }

    /// Upstream's `stripUrlProtocol`: the link reads as `demo.trycloudflare.com`.
    static func displayURL(_ url: String) -> String {
        guard let separator = url.range(of: "://") else { return url }
        return String(url[separator.upperBound...])
    }

    private static func status(
        _ kind: Kind, label: String, providerId: String?
    ) -> ScriptTunnelRowState {
        ScriptTunnelRowState(
            kind: kind, label: label, providerId: providerId, url: nil, isEphemeral: false,
            showsStop: true)
    }
}
#endif
