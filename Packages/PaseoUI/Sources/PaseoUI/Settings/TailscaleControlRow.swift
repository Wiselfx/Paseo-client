#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The Tailscale switch, its hint, and the Refresh button that appears while Tailscale is
/// unavailable or starting. Turning it off over the connection it would cut asks first.
struct TailscaleControlRow: View {
    let session: HostSession

    @Environment(\.openURL) private var openURL

    @State private var confirmTurnOff = false

    private static let downloadURL = "https://tailscale.com/download"

    private var store: TailscaleStore { session.tailscale }

    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tailscale")
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                Text(store.hint)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                if store.showInstallLink {
                    // en.ts:1972 devices.tailscale.install
                    Button("Get Tailscale", action: openDownload)
                        .font(.paseo(.footnote, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.tailscale.install")
                }
                if let error = store.error {
                    Text(error.message)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.failureInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.tailscale.error")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if store.showRefresh {
                TailscaleRefreshButton(session: session)
            }
            if store.showSwitch {
                Toggle("Tailscale", isOn: switchBinding)
                    .labelsHidden()
                    .tint(Palette.toggleTint)
                    .disabled(store.switchDisabled)
                    .accessibilityIdentifier("settings.tailscale.toggle")
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 44)
        // Deliberately on the row, not the Toggle: the confirmation can also be raised by the
        // host's answer to an earlier tap (`confirmationRequired`), after the in-flight change
        // has settled, so the row is the stable anchor for both paths.
        .confirmationDialog(
            // en.ts:1985-1988 confirmTitle / confirmMessage / confirmAction
            "Turn off Tailscale?",
            isPresented: $confirmTurnOff,
            titleVisibility: .visible
        ) {
            Button("Turn off", role: .destructive, action: turnOffConfirmed)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This device is connected through Tailscale and will lose its connection to the host."
            )
        }
    }

    /// `Binding(get:set:)` is deliberate here: the value is a derived control state (a pending
    /// change shows its target before the host answers), so there is no stored `Bool` to project.
    private var switchBinding: Binding<Bool> {
        Binding(
            get: { store.value ?? false },
            set: { setEnabled($0) }
        )
    }

    private func setEnabled(_ enabled: Bool) {
        // Turning off over the connection it would cut asks first; nothing changes until confirmed.
        if !enabled, store.status?.disconnectsCurrentConnection == true {
            confirmTurnOff = true
            return
        }
        Task {
            let confirmationRequired = await store.setEnabled(enabled, confirmed: false)
            // The status was stale: the host would cut this connection after all. Its answer has
            // already put the row back to on, so the question is asked over what is true.
            if confirmationRequired { confirmTurnOff = true }
        }
    }

    private func turnOffConfirmed() {
        Task { _ = await store.setEnabled(false, confirmed: true) }
    }

    private func openDownload() {
        if let url = URL(string: Self.downloadURL) { openURL(url) }
    }
}
#endif
