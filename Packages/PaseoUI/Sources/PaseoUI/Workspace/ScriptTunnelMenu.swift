#if canImport(UIKit)
import SwiftUI

/// A service row's tunnel commands in its context menu, driven by the same state as the tunnel
/// row. Upstream offers the picker only while no tunnel exists: a pending open shows nothing, a
/// live tunnel offers Open / Copy / Stop, and every other existing or failed tunnel offers Stop.
struct ScriptTunnelMenu: View {
    let state: ScriptTunnelRowState?
    let onPickProvider: () -> Void
    let onOpenURL: (URL) -> Void
    let onCopyURL: (URL) -> Void
    let onStop: () -> Void

    var body: some View {
        if let state {
            switch state.kind {
            case .offer:
                Divider()
                Button("Tunnel…", systemImage: "link", action: onPickProvider)
            case .ready:
                Divider()
                if let urlString = state.url, let url = URL(string: urlString) {
                    Button("Open tunnel URL", systemImage: "arrow.up.right.square") {
                        onOpenURL(url)
                    }
                    Button("Copy tunnel URL", systemImage: "doc.on.doc") {
                        onCopyURL(url)
                    }
                }
                stopButton
            case .connecting, .reconnecting, .failed:
                // An open in flight has no tunnel to stop yet, so it adds no menu section.
                if state.showsStop {
                    Divider()
                    stopButton
                }
            }
        }
    }

    private var stopButton: some View {
        Button("Stop tunnel", systemImage: "stop.fill", role: .destructive, action: onStop)
    }
}
#endif
