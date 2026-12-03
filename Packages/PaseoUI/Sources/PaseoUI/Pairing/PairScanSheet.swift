#if canImport(UIKit)
import AVFoundation
import SwiftUI
import UIKit
import VisionKit

// MARK: - Scan

/// QR scan via VisionKit (`DataScannerViewController`, QR only). One attempt at a time:
/// the first payload that looks like a pairing link stops recognizing and is handed back.
public struct PairScanSheet: View {
    /// Called once with the accepted raw payload. Nil means the user closed.
    public var onScanned: (String) -> Void
    /// Offer Paste instead of scanning (permission denied or unavailable).
    public var onUsePaste: (() -> Void)?
    /// True while the accepted payload is connecting; the frozen viewfinder becomes a wait.
    public var isAttempting: Bool

    public init(
        onScanned: @escaping (String) -> Void, onUsePaste: (() -> Void)? = nil,
        isAttempting: Bool = false
    ) {
        self.onScanned = onScanned
        self.onUsePaste = onUsePaste
        self.isAttempting = isAttempting
    }

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var failed = false
    @State private var permissionDenied = false
    @State private var granted = false
    @State private var didAccept = false

    public var body: some View {
        SheetScaffold("Scan QR", detents: .large) {
            if isAttempting {
                connectingContent
            } else if permissionDenied {
                deniedContent
            } else if failed {
                unavailableContent
            } else {
                scannerContent
            }
        }
        .task { await prepareScanner() }
        // Returning from Settings after granting the camera revives the viewfinder instead of
        // leaving the dead end up until the sheet is reopened.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, permissionDenied else { return }
            Task { await prepareScanner() }
        }
    }

    private var scannerContent: some View {
        VStack(spacing: 0) {
            QRScannerView(
                onPayload: { payload in
                    guard !didAccept else { return }
                    guard PairingLink.looksValid(payload) else { return }
                    didAccept = true
                    onScanned(payload)
                },
                onFailed: { failed = true },
                startWhen: granted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("Point the camera at the pairing QR code.")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.vertical, 10)
            // Manual entry: a VoiceOver user cannot aim a camera.
            if let onUsePaste {
                Button("Paste pairing link", action: onUsePaste)
                    .buttonStyle(.paseoSecondary)
                    .padding(.bottom, Space.sm)
                    .accessibilityIdentifier("pairing.scan.paste")
            }
        }
    }

    private var connectingContent: some View {
        VStack(spacing: Space.md) {
            ProgressView()
            Text("Connecting…")
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var deniedContent: some View {
        concernContent(
            title: "Camera permission",
            body: "Allow camera access to scan the pairing QR code from your host.",
            pasteHint: "Or paste the pairing link instead.",
            offersSettings: true)
    }

    private var unavailableContent: some View {
        concernContent(
            title: "QR scanning isn't available on this device.",
            body: nil,
            pasteHint: "Paste the pairing link instead.")
    }

    /// Checks the scanner and the camera permission; the sheet starts scanning once `granted`.
    private func prepareScanner() async {
        guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
            failed = true
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted: permissionDenied = true
        case .authorized:
            permissionDenied = false
            granted = true
        case .notDetermined:
            let grantedAccess = await AVCaptureDevice.requestAccess(for: .video)
            if grantedAccess { granted = true } else { permissionDenied = true }
        @unknown default: failed = true
        }
    }

    private func concernContent(
        title: String, body: String?, pasteHint: String, offersSettings: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text(title)
                .font(.paseo(title.count > 30 ? .callout : .body, weight: .semibold))
            if let body {
                Text(body)
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
            }
            if offersSettings, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button {
                    openURL(settings)
                } label: {
                    Text("Open Settings").frame(maxWidth: .infinity)
                }
                .buttonStyle(.paseoPrimary())
                .accessibilityIdentifier("pairing.scan.settings")
            }
            if let onUsePaste {
                Button(pasteHint, action: onUsePaste)
                    .buttonStyle(.paseoSecondary)
                    .accessibilityIdentifier("pairing.scan.paste")
            } else {
                Text(pasteHint)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Space.xl)
    }
}
#endif
