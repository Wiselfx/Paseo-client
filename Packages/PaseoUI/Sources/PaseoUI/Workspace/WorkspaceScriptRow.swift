#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// One configured `paseo.json` script: status, subtitle, its local address and tunnel, "View"
/// for its terminal, and start/stop.
struct WorkspaceScriptRow: View {
    let script: WorkspaceScript
    let workspaceId: String
    let isBusy: Bool
    /// Whether the script's terminal is one of the workspace's current terminals.
    let canShowTerminal: Bool
    let supportsTunnels: Bool
    let tunnelStore: ScriptTunnelStore
    let onOpenService: (URL) -> Void
    let onShowTerminal: (String) -> Void
    let onToggle: () -> Void
    let onRestart: () -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.toast) private var toast
    @State private var showsTunnelPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.md) {
                StatusDot(dotKind)
                VStack(alignment: .leading, spacing: 2) {
                    Text(script.scriptName)
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let serviceURL {
                    Button {
                        onOpenService(serviceURL)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.glyph(.regular, weight: .regular))
                            .foregroundStyle(Palette.secondaryInk)
                            .frame(width: 36, height: 36)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("View service \(script.scriptName)")
                }
                if canShowTerminal, let terminalId = script.terminalId {
                    Button {
                        Haptics.selection()
                        onShowTerminal(terminalId)
                    } label: {
                        Text("View")
                            .font(.paseo(.footnote, weight: .medium))
                            .foregroundStyle(Palette.secondaryInk)
                            .frame(minHeight: 30)
                            .padding(.horizontal, Space.md)
                            .overlay { Capsule().strokeBorder(Palette.cardBorder, lineWidth: 0.5) }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show terminal for \(script.scriptName)")
                }
                WorkspaceScriptActionButton(script: script, isBusy: isBusy, action: onToggle)
            }
            if let local = localTarget {
                HStack(spacing: Space.sm) {
                    Text(local.hostLabel)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel(
                            "Service address \(local.hostLabel) for \(script.scriptName)")
                    Spacer(minLength: Space.sm)
                    ScriptTunnelIconButton(
                        systemName: "doc.on.doc",
                        label: "Copy URL for \(script.scriptName)",
                        action: { copy(local.url) })
                }
                .padding(.leading, Space.xl)
                .padding(.vertical, 2)
            }
            if let state = tunnelState {
                WorkspaceScriptTunnelRow(
                    state: state,
                    scriptName: script.scriptName,
                    providerLabel: state.providerId.map {
                        tunnelStore.providerLabel(for: $0)
                    },
                    errorMessage: tunnelStore.error(
                        for: script.scriptName, in: workspaceId),
                    isClosing: tunnelStore.isClosing(script.scriptName, in: workspaceId),
                    onPickProvider: { showsTunnelPicker = true },
                    onOpenURL: { openURL($0) },
                    onCopyURL: { copy($0.absoluteString) },
                    onStop: stopTunnel)
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 48)
        .contextMenu {
            Button("Restart", systemImage: "arrow.clockwise", action: onRestart)
            let urlTargets = ScriptURLTarget.targets(for: script)
            if urlTargets.count > 1 {
                Menu("Choose URL", systemImage: "link") {
                    ForEach(urlTargets) { target in
                        Button {
                            copy(target.url)
                        } label: {
                            VStack(alignment: .leading) {
                                Text("Copy \(target.title) URL")
                                Text(target.hostLabel)
                                    .font(.paseo(.caption))
                                    .foregroundStyle(Palette.secondaryInk)
                            }
                        }
                    }
                }
            }
            if let serviceURL {
                Button("Copy URL", systemImage: "doc.on.doc") {
                    copy(serviceURL.absoluteString)
                }
            }
            if letsTunnel {
                Divider()
                if let tunnel = script.tunnel, tunnel.state == .ready, let url = tunnel.url {
                    Button("Open tunnel URL", systemImage: "arrow.up.right.square") {
                        if let tunnelURL = URL(string: url) { openURL(tunnelURL) }
                    }
                    Button("Copy tunnel URL", systemImage: "doc.on.doc") { copy(url) }
                    Button("Stop tunnel", systemImage: "stop.fill", role: .destructive) {
                        stopTunnel()
                    }
                } else {
                    Button("Tunnel…", systemImage: "link") { showsTunnelPicker = true }
                }
            }
        }
        .sheet(isPresented: $showsTunnelPicker) {
            ScriptTunnelPicker(
                scriptName: script.scriptName, workspaceId: workspaceId, store: tunnelStore)
        }
    }

    /// The running service's loopback address, as the host reports it. New daemons send only a
    /// port, so this is the row's one reachable link; 0.17.4 keeps its proxy options in the menu.
    private var localTarget: ScriptURLTarget? {
        guard script.lifecycle == .running else { return nil }
        return ScriptURLTarget.local(for: script)
    }

    private var serviceURL: URL? {
        guard script.lifecycle == .running else { return nil }
        // A 0.17.4 host still advertises proxy URLs, and those are the ones a phone can reach;
        // new daemons removed the proxy and report only a port, so fall back to localhost.
        if let preferred = script.preferredURL, let url = URL(string: preferred) { return url }
        if let direct = ScriptURLTarget.local(for: script)?.url {
            return URL(string: direct)
        }
        return nil
    }

    private var tunnelState: ScriptTunnelRowState? {
        ScriptTunnelRowState.resolve(
            script: script, supportsTunnels: supportsTunnels,
            isOpening: tunnelStore.isOpening(script.scriptName, in: workspaceId))
    }

    private var letsTunnel: Bool {
        supportsTunnels && script.type == .service && script.lifecycle == .running
            && script.port != nil
    }

    private func copy(_ text: String) {
        Clipboard.copy(text, toast: toast)
        Haptics.light()
    }

    private func stopTunnel() {
        Task {
            let stopped = await tunnelStore.closeTunnel(
                scriptName: script.scriptName, in: workspaceId)
            if !stopped {
                toast?.show(
                    tunnelStore.error(for: script.scriptName, in: workspaceId)
                        ?? "Failed to stop tunnel for \(script.scriptName)")
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        switch script.lifecycle {
        case .running: parts.append(String(localized: "Running", bundle: #bundle))
        case .stopped: parts.append(String(localized: "Stopped", bundle: #bundle))
        case .unknown: parts.append(String(localized: "Unknown", bundle: #bundle))
        }
        switch script.health {
        case .healthy: parts.append(String(localized: "healthy", bundle: #bundle))
        case .unhealthy: parts.append(String(localized: "unhealthy", bundle: #bundle))
        case .unknown, .none: break
        }
        if let port = script.port { parts.append(":\(port)") }
        if script.lifecycle == .stopped, let code = script.exitCode, code != 0 {
            parts.append(String(localized: "exit \(code)", bundle: #bundle))
        }
        return parts.joined(separator: " · ")
    }

    private var dotKind: StatusDot.State {
        switch script.lifecycle {
        case .running:
            return script.health == .unhealthy ? .failed : .running
        case .stopped:
            return (script.exitCode ?? 0) != 0 ? .failed : .idle
        case .unknown:
            return .idle
        }
    }
}
#endif
