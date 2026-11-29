#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The connection and the catch-up that follows it, as a standing toast: it never takes layout and
/// never asks for a tap. The socket retries on its own; this view also nudges it on foreground, when
/// the network comes back, and on a slow timer after a refusal. A reconnected chat keeps reporting
/// progress ("Updating messages") until its timeline catches up, so cached messages never look
/// current at the moment the socket returns. Upstream: `packages/app/src/timeline/sync-status.tsx`.
struct ConnectionStatusToast: View {
    let session: HostSession
    let toast: ToastCenter

    /// SA47: background hosts wake with the primary. Nil outside the app.
    @Environment(\.hostSwitch) private var hostSwitch

    private enum Phase: Equatable {
        case connected
        case reconnecting
        case updating
        case refused
    }

    private var phase: Phase {
        switch session.connection {
        case .idle: .connected
        case .connected: session.isResyncing ? .updating : .connected
        case .connecting, .reconnecting: .reconnecting
        case .failed: .refused
        }
    }

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .task(id: phase) { await drive(phase) }
            .task { await watchNetwork() }
            .onDisappear { toast.setStatus(nil) }
    }

    private func drive(_ phase: Phase) async {
        switch phase {
        case .connected:
            toast.setStatus(nil)
        case .updating:
            // Keep the standing status quiet. A catch-up that completes within a second never
            // shows, and after a visible reconnect "Reconnecting…" stays up through this window,
            // so an unchanged chat never flashes a second toast; only a catch-up still running
            // after the quiet window switches its words to "Updating messages" in place.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            toast.setStatus(
                .init(message: "Updating messages", systemImage: nil, showsProgress: true))
        case .reconnecting:
            // A blip that heals within a second never shows; an already showing status just
            // changes its words.
            if toast.status == nil {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
            toast.setStatus(.init(message: "Reconnecting…", systemImage: nil, showsProgress: true))
        case .refused:
            toast.setStatus(
                .init(message: "Can't reach the host · retrying", systemImage: nil, showsProgress: true))
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                reconnectAllHosts()
            }
        }
    }

    /// One nudge for the whole fleet when the app knows it, or for this session outside the app
    /// (previews, the package harness).
    private func reconnectAllHosts() {
        if let hostSwitch {
            hostSwitch.reconnectAll()
        } else {
            session.reconnectNow()
        }
    }

    /// A network that comes back is the best moment to retry, not the next backoff step.
    private func watchNetwork() async {
        let monitor = NetworkPathMonitor()
        monitor.onChange = { _, _, _, offline in
            if !offline { reconnectAllHosts() }
        }
        // Lives as long as this view; cancellation ends the sleep and releases the monitor.
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
        monitor.stop()
    }
}
#endif
