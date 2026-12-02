#if canImport(UIKit)
import SwiftUI

/// The destructive Stop action on a tunnel row, replaced by an in-flight spinner while the
/// close request is running. The spinner keeps the button's footprint so the row does not jump.
struct ScriptTunnelStopControl: View {
    let scriptName: String
    let isClosing: Bool
    let action: () -> Void

    var body: some View {
        if isClosing {
            ProgressView()
                .controlSize(.mini)
                .tint(Palette.secondaryInk)
                .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                .accessibilityLabel("Stopping tunnel for \(scriptName)")
        } else {
            ScriptTunnelIconButton(
                systemName: "stop.fill", label: "Stop tunnel for \(scriptName)",
                tint: Palette.failureInk, role: .destructive, action: action)
        }
    }
}
#endif
