#if canImport(UIKit)
import CoreImage
import CoreImage.CIFilterBuiltins
import PaseoStore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings → Host → "Pair a device": renders the daemon's pairing offer as a QR the phone
/// scans, with the copyable link beside it. Upstream is Paseo Desktop's
/// `pair-device-section.tsx`; every user-facing string below cites its `en.ts` line
/// (`pairing.device.*` at en.ts:1968-1993, section title at en.ts:2915, row title at
/// en.ts:2916).
///
/// The offer URL is a credential: it lives only in store state until this page closes
/// (`clearPairingOffer()` on disappear), it is never logged, and the Copy button marks the
/// pasteboard local-only with a short expiration.
struct PairDevicePage: View {
    let session: HostSession

    @State private var copied = false
    @State private var confirmEnableRelay = false
    @State private var enableFailed: String?
    /// The rasterized QR for the current URL. Starts pending so the first frame never flashes
    /// "unavailable" before the render runs.
    @State private var qr: QRState = .pending

    private enum QRState {
        case pending
        case image(UIImage)
        case unavailable
    }


    var body: some View {
        PageList {
            Section {
                VStack(alignment: .leading, spacing: Space.md) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.lg)
                .panelRow()
            } header: {
                Text("Pair devices") // en.ts:2915 pairDevices.title
            }
        }
        .inlinePageTitle("Pair a device")
        .task {
            if case .idle = session.hostSettings.pairingOfferState {
                await session.hostSettings.loadPairingOffer()
            }
        }
        .onDisappear {
            session.hostSettings.clearPairingOffer()
        }
    }

    @ViewBuilder private var content: some View {
        switch session.hostSettings.pairingOfferState {
        case .idle, .loading:
            HStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                // en.ts:1969 loadingOffer
                Text("Loading pairing offer...")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Space.xxl)
        case .failed(let message):
            VStack(alignment: .leading, spacing: Space.sm) {
                if message == "Pairing offer unavailable." {
                    // en.ts:1985 unavailable — one line, upstream shows it alone.
                    Text(message)
                        .font(.paseo(.callout, weight: .medium))
                        .foregroundStyle(Palette.ink)
                } else {
                    // en.ts:1970 failedToLoadOffer
                    Text("Couldn't load the pairing offer.")
                        .font(.paseo(.callout, weight: .medium))
                        .foregroundStyle(Palette.ink)
                    Text(message)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                }
                // en.ts:1991 retry
                Button("Try again") {
                    Task { await session.hostSettings.loadPairingOffer() }
                }
                .buttonStyle(.paseoSecondary)
                .accessibilityIdentifier("pairDevice.retry")
            }
        case .received(let url, let relayEnabled):
            if relayEnabled, !url.isEmpty {
                offerContent(url: url)
            } else {
                relayDisabledContent
            }
        }
    }

    private func offerContent(url: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // en.ts:1986 hint
            Text("Scan this QR code with Paseo on your phone, or copy the link below.")
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
            switch qr {
            case .pending:
                // Hold the QR's square so the link and security note do not jump when it lands.
                ProgressView()
                    .frame(width: 220, height: 220)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Drawing pairing QR code")
            case .image(let image):
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(maxWidth: 220)
                    // Upstream qrTile: white tile with padding (a QR needs a light surround).
                    .padding(Space.md)
                    .background(Color.white, in: .rect(cornerRadius: Radius.lg))
                    .accessibilityLabel("Pairing QR code") // en.ts:1990 qrAccessibility
            case .unavailable:
                // en.ts:1989 qrUnavailable
                Text("QR code unavailable.")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
            }
            HStack(spacing: Space.sm) {
                Text(url)
                    .font(.paseo(.codeSmall))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    Self.copySensitive(url: url)
                    copied = true
                } label: {
                    // en.ts:1992 copy / en.ts:1993 copied
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.paseo(.footnote, weight: .medium))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("pairDevice.copy")
                .accessibilityLabel(copied ? "Copied" : "Copy pairing link")
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    copied = false
                }
                .paseoFeedback(.light, trigger: copied) { _, new in new }
            }
            // en.ts:1987-1988 securityWarning
            Text("Treat this pairing link like a password. Anyone with it can access this host.")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
        }
        .task(id: url) {
            qr = .pending
            let image = Self.qrImage(for: url)
            qr = image.map(QRState.image) ?? .unavailable
        }
    }

    private var relayDisabledContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            // en.ts:1971 relayDisabled
            Text("Relay is not enabled. Enable relay to pair a device.")
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
            if session.hostSettings.supportsRelayConfig {
                Button {
                    confirmEnableRelay = true
                } label: {
                    // en.ts:1977 enableRelay
                    Text(session.hostSettings.isSaving ? "Enabling..." : "Enable relay") // en.ts:1978 enablingRelay
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.paseoPrimary(isWorking: session.hostSettings.isSaving))
                .disabled(session.hostSettings.isSaving)
                .accessibilityIdentifier("pairDevice.enableRelay")
                // On the trigger, not the page, so the dialog animates from the button.
                .confirmationDialog(
                    // en.ts:1972 enableTitle
                    "Enable relay?",
                    isPresented: $confirmEnableRelay,
                    titleVisibility: .visible
                ) {
                    // en.ts:1977 enableRelay
                    Button("Enable relay") {
                        Task { await enableRelay() }
                    }
                    // en.ts:1979 notNow
                    Button("Not now", role: .cancel) {}
                } message: {
                    // en.ts:1973-1974 enableDescription
                    Text("Relay lets this device connect from anywhere. Pairing traffic is end-to-end encrypted.")
                }
            } else {
                // en.ts:1984 updateRequired
                Text("Update the host to enable relay from Paseo Desktop.")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
            }
            if let enableFailed, !enableFailed.isEmpty {
                Text(enableFailed)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.failureInk)
            }
        }
    }

    private func enableRelay() async {
        enableFailed = nil
        guard await session.hostSettings.enableRelay() else {
            // hostSettings.error already carries the daemon's wording.
            enableFailed = session.hostSettings.error
            return
        }
        await session.hostSettings.loadPairingOffer()
    }

    /// Crisp QR: scaled with nearest-neighbour interpolation, error correction M
    /// (upstream `QRCode.toString(..., { errorCorrectionLevel: "M", margin: 1 })`,
    /// pair-device-section.tsx:78-89). The render rect is the scaled image's own extent
    /// (S1 review fix); the white tile in the view supplies the quiet zone (upstream
    /// qrTile), since the generator emits no margin.
    nonisolated static func qrImage(for url: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        // One context for the app's lifetime: building a CIContext per call was a visible stall on
        // the first frame. CIContext is thread-safe.
        guard let cg = ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    nonisolated(unsafe) private static let ciContext = CIContext()

    /// Local-only pasteboard with a short expiration: the link never leaves this device
    /// (no iCloud clipboard) and dies two minutes later. The URL is a credential, so it must
    /// not also be copyable through `.textSelection`.
    @MainActor private static func copySensitive(url: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: url]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
    }

}
#endif
