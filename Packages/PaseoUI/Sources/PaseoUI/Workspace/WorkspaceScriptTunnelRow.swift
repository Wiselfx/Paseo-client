#if canImport(UIKit)
import SwiftUI

/// The tunnel line under a running service's local address.
///
/// Offer, progress, ready link and failure each keep one short line; the full URL and provider
/// never widen the row. Actions are passed in so the row stays a pure presentation view.
struct WorkspaceScriptTunnelRow: View {
    let state: ScriptTunnelRowState
    let scriptName: String
    let providerLabel: String?
    let openError: String?
    let onPickProvider: () -> Void
    let onOpenURL: (URL) -> Void
    let onCopyURL: (URL) -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Space.sm) {
                switch state.kind {
                case .offer:
                    offerButton
                case .ready:
                    readyContent
                case .connecting, .reconnecting:
                    statusContent
                case .failed:
                    failureContent
                }
            }
            if state.kind == .ready, state.isEphemeral {
                Text("Temporary URL")
                    .font(.paseo(.caption2))
                    .foregroundStyle(Palette.tertiaryInk)
            }
            if state.kind == .offer, let openError {
                Text(openError)
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.failureInk)
                    .lineLimit(3)
            }
        }
        .padding(.leading, Space.xl)
        .padding(.vertical, 2)
    }

    private var offerButton: some View {
        Button(action: onPickProvider) {
            HStack(spacing: Space.xs) {
                Text(state.label)
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.glyph(.small, weight: .regular))
                    .foregroundStyle(Palette.tertiaryInk)
            }
            .frame(minHeight: Metrics.hitSize)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tunnel for \(scriptName)")
    }

    @ViewBuilder private var readyContent: some View {
        Text(state.label)
            .font(.paseo(.caption))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.middle)
            .accessibilityLabel(
                "\(state.label), \(providerLabel ?? "tunnel") URL for \(scriptName)")
        Spacer(minLength: Space.sm)
        if let urlString = state.url, let url = URL(string: urlString) {
            ScriptTunnelIconButton(
                systemName: "arrow.up.right.square",
                label: "Open tunnel URL for \(scriptName)",
                action: { onOpenURL(url) })
            ScriptTunnelIconButton(
                systemName: "doc.on.doc",
                label: "Copy tunnel URL for \(scriptName)",
                action: { onCopyURL(url) })
        }
        ScriptTunnelIconButton(
            systemName: "stop.fill", label: "Stop tunnel for \(scriptName)",
            tint: Palette.failureInk, role: .destructive, action: onStop)
    }

    @ViewBuilder private var statusContent: some View {
        ProgressView()
            .controlSize(.mini)
            .tint(Palette.secondaryInk)
        Text(state.label)
            .font(.paseo(.caption))
            .foregroundStyle(Palette.secondaryInk)
            .lineLimit(1)
            .accessibilityLabel(statusAccessibilityLabel)
        Spacer(minLength: Space.sm)
        if state.showsStop {
            ScriptTunnelIconButton(
                systemName: "stop.fill", label: "Stop tunnel for \(scriptName)",
                tint: Palette.failureInk, role: .destructive, action: onStop)
        }
    }

    private var statusAccessibilityLabel: String {
        let provider = providerLabel.map { "with \($0)" } ?? "tunnel"
        return "\(state.label) \(provider) for \(scriptName)"
    }

    @ViewBuilder private var failureContent: some View {
        Text(state.label)
            .font(.paseo(.caption))
            .foregroundStyle(Palette.failureInk)
            .lineLimit(3)
            .accessibilityLabel("Tunnel failed for \(scriptName): \(state.label)")
        Spacer(minLength: Space.sm)
        ScriptTunnelIconButton(
            systemName: "stop.fill", label: "Stop tunnel for \(scriptName)",
            tint: Palette.failureInk, role: .destructive, action: onStop)
    }
}
#endif
