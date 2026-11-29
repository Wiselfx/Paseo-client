#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Overview's "Update daemon" card: updates a remote daemon to the latest
/// published version, shows the daemon's progress phases, and reports the replacement worker's
/// version once it answers.
///
/// Shown when the daemon differs from the release this client tracks and the daemon advertises
/// `features.daemonSelfUpdate` or is managed by Paseo Desktop, plus after a successful update so
/// the result stays visible. Upstream:
/// `packages/app/src/screens/settings/host-page.tsx:579-765`.
struct DaemonUpdateCard: View {
    let session: HostSession

    @State private var confirming = false

    private var hostSettings: HostSettingsStore { session.hostSettings }

    @ViewBuilder var body: some View {
        if shouldShowCard {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Update daemon")
                            .font(.paseo(.body))
                            .foregroundStyle(Palette.ink)
                        Text(hintText)
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: askForConfirmation) {
                        Text(buttonLabel)
                            .font(.paseo(.footnote, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .disabled(buttonDisabled)
                    .accessibilityIdentifier("settings.daemonUpdate")
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
                .frame(minHeight: 44)

                switch hostSettings.daemonUpdate {
                case .complete(let workerVersion):
                    InlineBanner(
                        .success,
                        title: "Worker updated to \(workerVersion)",
                        message: "The running supervisor retains its original code. Its launcher must stop and start it to refresh the supervisor.",
                        systemImage: "checkmark.circle"
                    )
                    .padding(.horizontal, Space.lg)
                    .padding(.bottom, Space.md)
                case .failed(let title, let message):
                    InlineBanner(
                        .failure, title: title, message: message,
                        systemImage: "xmark.octagon")
                        .padding(.horizontal, Space.lg)
                        .padding(.bottom, Space.md)
                case .idle, .updating:
                    EmptyView()
                }
            }
            .panelRow()
            .confirmationDialog(
                "Update \(hostName)",
                isPresented: $confirming,
                titleVisibility: .visible
            ) {
                Button("Update", action: startUpdate)
                Button("Cancel", role: .cancel) { confirming = false }
            } message: {
                Text(
                    "This will update the daemon to the latest version and restart it. Running agents will be briefly interrupted."
                )
            }
        }
    }

    private var shouldShowCard: Bool {
        if case .complete = hostSettings.daemonUpdate { return true }
        return versionMismatch && (hostSettings.supportsSelfUpdate || hostSettings.desktopManaged)
    }

    /// The daemon's version is the one it reported in `server_info`; a missing version on either
    /// side never shows the card (upstream `isVersionMismatch`). The client compares against the
    /// release it tracks, not the bundle version: the app and daemon are versioned apart.
    private var versionMismatch: Bool {
        DaemonUpdateVersion.isMismatch(
            app: DaemonUpdateVersion.clientDaemonRelease,
            daemon: session.serverInfo?.version)
    }

    private var hintText: String {
        if hostSettings.desktopManaged {
            return "This daemon is managed by Paseo Desktop. Update Paseo Desktop on the host."
        }
        return "Update the daemon to the latest version and restart it"
    }

    private var isConnected: Bool {
        if case .connected = session.connection { return true }
        return false
    }

    private var isUpdating: Bool {
        if case .updating = hostSettings.daemonUpdate { return true }
        return false
    }

    private var buttonDisabled: Bool {
        hostSettings.desktopManaged || isUpdating || !isConnected
    }

    private var buttonLabel: String {
        guard case .updating(let phase) = hostSettings.daemonUpdate else { return "Update" }
        switch phase {
        case .starting: return "Preparing update..."
        case .downloading: return "Downloading packages..."
        case .installing: return "Installing..."
        case .complete: return "Update complete, restarting..."
        }
    }

    private var hostName: String {
        session.serverInfo?.hostname ?? "Paseo host"
    }

    private func askForConfirmation() {
        Haptics.light()
        confirming = true
    }

    private func startUpdate() {
        confirming = false
        Task { await hostSettings.updateDaemon() }
    }
}
#endif
