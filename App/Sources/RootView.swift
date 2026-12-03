import CoreSpotlight
import PaseoStore
import PaseoUI
import SwiftUI

/// The composition root: connect, then hand the live session to the ClaudeUI shell.
/// Features never know about each other; they're wired together only here.
struct RootView: View {
    @Bindable var model: AppModel
    @Bindable var notifications: NotificationCoordinator
    @Environment(\.scenePhase) private var scenePhase
    /// The system text size; Content size shifts it and Code size shifts code containers.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(ClaudeAppearance.storageKey) private var appearance = ClaudeAppearance.system.rawValue
    @AppStorage(ClaudeAccent.storageKey) private var accent = ClaudeAccent.paseo.rawValue
    @AppStorage(ClaudeTextScale.contentStorageKey) private var contentTextSize = ClaudeTextScale.Content.medium.rawValue
    @AppStorage(ClaudeTextScale.codeStorageKey) private var codeFontSize = ClaudeTextScale.Code.medium.rawValue
    /// First-run welcome: shown before the first successful host connection, and only while
    /// no saved host exists and nothing has been attempted.
    @AppStorage("paseo.welcome.completed") private var welcomeCompleted = false
    // Pairing flow (R18): one sheet, driven by this enum, so step transitions swap the
    // content instead of racing dismiss-against-present (dismissals clear the item).
    @State private var pairingSheet: PairingSheet?
    /// The in-flight pairing attempt (S1): Connect is disabled and its completion is the
    /// only one that may touch sheet state.
    @State private var pairingAttempt: UUID?
    /// M20: a navigation link waiting for the shell (agent / workspace / host / open project).
    /// Set only after its host is the connected one, so a cold launch and a host switch both
    /// land in the same place.
    @State private var deepLinkTarget: DeepLink?
    /// A plain message for a link we cannot route (unsupported route, unknown host, no hosts).
    @State private var deepLinkMessage: DeepLinkNotice?
    /// A `paseo://welcome` link arrived before any host is connected: show onboarding even when
    /// the first-run flag would otherwise have moved on to the connection form.
    @State private var welcomeRequested = false
    /// The add-host methods sheet chose Direct: present the form once the methods sheet is gone,
    /// so two sheets never race.
    @State private var presentsAddHostDirect = false
    /// Scan/paste chosen in the same sheet: presented on its dismissal for the same reason.
    @State private var pendingAddHostPairing: PairingSheet?

    /// One deep-link host question. `id` is fresh per request so re-opening the chooser for a
    /// second link always presents.
    struct HostChoice: Identifiable {
        let id = UUID()
        let link: DeepLink
        let hosts: [DeepLinkHost]
    }

    /// One pairing question or prompt. The `id` follows the offer, not the failure: a wrong
    /// password updates the password sheet in place (and clears the field, S2) instead of
    /// re-presenting it, so the typed link/password and the keyboard survive.
    struct PendingPairing: Identifiable {
        let id = UUID()
        let offer: ConnectionOffer
        let kind: HostConfirmationKind
    }

    /// One deep-link message for the alert. `alert(_:item:)` needs an identity, and a fresh
    /// `id` per message presents a repeated message again.
    struct DeepLinkNotice: Identifiable {
        let id = UUID()
        let message: String
    }

    enum PairingSheet: Identifiable {
        case scan
        case paste(error: String?)
        case confirm(PendingPairing)
        case password(PendingPairing, error: String?)
        /// A direct-link exact match connecting with no sheet of its own, so the wait is visible.
        case connecting(PendingPairing)
        case chooseHost(HostChoice)

        var id: String {
            switch self {
            // Identity follows the step, never the error: an in-place failure must keep the
            // sheet (and anything typed into it) alive instead of re-presenting it.
            case .scan: "scan"
            case .paste: "paste"
            case .confirm(let pending): "confirm.\(pending.id)"
            case .password(let pending, _): "password.\(pending.id)"
            case .connecting(let pending): "connecting.\(pending.id)"
            case .chooseHost(let choice): "chooseHost.\(choice.id)"
            }
        }
    }

    private var appearanceChoice: ClaudeAppearance {
        ClaudeAppearance(rawValue: appearance) ?? .system
    }

    @ViewBuilder private func connectForm(status: ConnectView.Status) -> some View {
        ConnectView(
            host: $model.host, port: $model.port, password: $model.password,
            useTLS: $model.useTLS, connectionURI: $model.connectionURI,
            directConnectionMode: $model.directConnectionMode,
            status: status, hosts: model.savedHostsSnapshot,
            uriPromptHost: model.uriPromptHost, uriPromptPassword: $model.uriPromptPassword,
            onSetURIPrompt: { model.uriPrompt = $0 },
            onConnect: { Task { await model.connect() } },
            onRelayLink: { payload in stagePairing(payload) },
            onConnectSaved: { id in Task { await model.connectToSaved(id) } },
            onForgetSaved: { id in model.forgetSavedHost(id) },
            onRenameSaved: { id, label in model.renameSavedHost(id, label: label) })
    }

    /// First run, or a `paseo://welcome` link, shows onboarding before the connection form. The
    /// link keeps it up even after the first-run flag has been set — but never past a saved host:
    /// the saved-host list is this app's welcome screen, so a link requested once must not
    /// resurrect first-run onboarding after a later connection and disconnect.
    private func showsWelcome(status: ConnectView.Status) -> Bool {
        guard model.savedHostsSnapshot.isEmpty else { return false }
        if welcomeRequested { return true }
        guard !welcomeCompleted else { return false }
        if case .idle = status { return true }
        return false
    }

    /// Content size steps the whole shell's Dynamic Type; code size shifts code containers.
    private var contentStep: Int {
        (ClaudeTextScale.Content(rawValue: contentTextSize) ?? .medium).step
    }

    private var codeStep: Int {
        (ClaudeTextScale.Code(rawValue: codeFontSize) ?? .medium).step
    }

    private var pureBlack: Bool {
        appearanceChoice.isPureBlack
    }

    var body: some View {
        let _ = PaseoPerf.body("Root")
        Group {
            switch model.phase {
            case .setup(let status):
                if model.showsLaunchSkeleton {
                    // A saved host is connecting: the shell's first frame, never the form (§1).
                    LaunchSkeleton()
                } else if showsWelcome(status: status) {
                    WelcomeView(
                        onScan: { pairingSheet = .scan },
                        onPaste: { pairingSheet = .paste(error: nil) }
                    ) { connectForm(status: status) }
                } else {
                    connectForm(status: status)
                }
            case .connected(let session):
                // SA47: the shell, attention delivery and the per-session identity live in one
                // view so the simulator harness renders the app's own composition (and a
                // removed key breaks the harness test, not a private copy of it).
                HostShellView(
                    session: session, onDisconnect: { model.disconnect() },
                    notificationTarget: $notifications.pendingTarget,
                    deepLinkTarget: $deepLinkTarget,
                    deliverAttention: { intents in await notifications.deliver(intents) }
                )
                // The coordinator itself: one object for the app's lifetime, so Settings never
                // updates because the actions were re-created.
                .environment(\.notificationActions, notifications)
                // Glance snapshot on backgrounding (G14): the widgets show what
                // the app last saw, honestly timestamped.
                .onChange(of: scenePhase) { _, phase in
                    handleScenePhase(phase, session: session)
                }
                // SA47: a failed switch/add-host connect keeps this shell up and reports here.
                .alert(model.hostConnectFailure?.message ?? "", item: $model.hostConnectFailure) { _ in
                    Button("OK", role: .cancel) {}
                }
            }
        }
        .dynamicTypeSize(dynamicTypeSize.shifted(by: contentStep))
        .environment(\.codeSizeStep, codeStep)
        .environment(\.pureBlack, pureBlack)
        // The variant surfaces (Zinc, Midnight, Claude, Ghostty) are a bridged UIKit trait like
        // Pure black, so every view and presented sheet repaints in place (H4 §3).
        .environment(\.themeChoice, appearanceChoice)
        .environment(\.accent, ClaudeAccent(rawValue: accent) ?? .paseo)
        // Light / Dark / Pure black / System is a window trait, not a SwiftUI preference: the
        // Settings sheet is its own hosting controller and has to follow while it is open (H4 §3).
        // No `.preferredColorScheme` here: it cannot reach a presented sheet, and it cannot return
        // to the OS style at all.
        .background {
            WindowAppearance(style: UIUserInterfaceStyle(appearanceChoice))
                .frame(width: 0, height: 0)
        }
        .environment(\.hostSwitch, model.hostContext)
        .environment(\.hostFleet, model.fleet)
        .sheet(
            isPresented: $model.addHostRequested,
            onDismiss: {
                if presentsAddHostDirect {
                    presentsAddHostDirect = false
                    model.addHostDirectRequested = true
                }
                if let pending = pendingAddHostPairing {
                    pendingAddHostPairing = nil
                    pairingSheet = pending
                }
            }
        ) {
            AddHostMethodsSheet(
                onDirect: {
                    presentsAddHostDirect = true
                    model.addHostRequested = false
                },
                onScan: {
                    pendingAddHostPairing = .scan
                    model.addHostRequested = false
                },
                onPaste: {
                    pendingAddHostPairing = .paste(error: nil)
                    model.addHostRequested = false
                })
        }
        // Additive direct form: the shell (and therefore Settings) stays up underneath it. It is
        // the same ConnectView the first-run screen uses, reporting to `addHostStatus` so a
        // failure never replaces the shell.
        .sheet(
            isPresented: $model.addHostDirectRequested,
            onDismiss: {
                model.addHostStatus = .idle
                // A prompt belongs to the sheet's attempt, not the next one.
                model.uriPrompt = nil
            }
        ) {
            ConnectView(
                host: $model.host, port: $model.port, password: $model.password,
                useTLS: $model.useTLS, connectionURI: $model.connectionURI,
                directConnectionMode: $model.directConnectionMode,
                status: model.addHostStatus, hosts: model.savedHostsSnapshot,
                uriPromptHost: model.uriPromptHost, uriPromptPassword: $model.uriPromptPassword,
                onSetURIPrompt: { model.uriPrompt = $0 },
                onConnect: { Task { await model.connectAddedHost() } },
                onRelayLink: { payload in
                    model.addHostDirectRequested = false
                    stagePairing(payload)
                },
                onConnectSaved: { id in
                    model.addHostDirectRequested = false
                    Task { await model.connectToSaved(id) }
                },
                onForgetSaved: { id in model.forgetSavedHost(id) },
                onRenameSaved: { id, label in model.renameSavedHost(id, label: label) },
                initiallyShowsDirectForm: true)
        }
        .sheet(item: $pairingSheet) { sheet in
            PairingSheetContent(
                sheet: sheet, isAttempting: pairingAttempt != nil,
                hostName: { offer in displayName(for: offer) },
                onPayload: { payload in stagePairing(payload) },
                onUsePaste: { pairingSheet = .paste(error: nil) },
                onPair: { pending, password, fromPassword in
                    attemptPairing(pending, password: password, fromPassword: fromPassword)
                },
                onChooseHost: { choice, host in
                    pairingSheet = nil
                    openDeepLink(choice.link, on: host)
                })
        }
        // Launch's expensive half: the Keychain, the host migration, the snapshot, the first
        // connect. `init` stays cheap so this frame is on screen first (§1).
        .task { await model.start() }
        .onOpenURL { url in
            handleDeepLink(url)
        }
        // SA47: the All-hosts sidebar switched primary and asked the shell to open an agent.
        .onChange(of: model.pendingDeepLink) { _, link in
            guard let link else { return }
            model.pendingDeepLink = nil
            deepLinkTarget = link
        }
        // Background hosts keep a presence heartbeat too (SA47): mirror the scene phase for them
        // even though only the primary's shell observes it.
        .onChange(of: scenePhase) { _, phase in
            model.setAppIsVisible(phase == .active)
        }
        // A Spotlight agent result routes through the same deep-link path (G16):
        // the id carries no host, so the persisted directory resolves it.
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            handleSpotlight(activity)
        }
        .alert(deepLinkMessage?.message ?? "", item: $deepLinkMessage) { _ in
            Button("OK", role: .cancel) {}
        }
        .onChange(of: model.relayPasswordRequest) { _, request in
            guard let request else { return }
            // S3: a saved relay host rejected the stored password; ask again here.
            // Clear the request after consuming (N6): a stale non-nil value is a trap.
            model.relayPasswordRequest = nil
            pairingSheet = .password(
                PendingPairing(offer: request.offer, kind: .newHost), error: nil)
        }
    }

    /// Draft writes are coalesced (200 ms); leaving the app flushes the last keystrokes
    /// whatever screen is up (R1.A; upstream flushes its draft storage on AppState,
    /// `packages/app/src/app/_layout.tsx:997`), and writes the glance snapshot (G14).
    /// Returning to the front nudges every connected host, not only the one on screen (SA47).
    private func handleScenePhase(_ phase: ScenePhase, session: HostSession) {
        switch phase {
        case .active:
            model.reconnectHosts()
        case .background:
            DraftStore.shared.flush()
            Task { await model.publishGlanceSnapshot(session: session, force: true) }
        default:
            break
        }
    }

    /// A Spotlight agent result routes through the same deep-link path (G16): the id carries
    /// no host, so the persisted directory resolves it.
    private func handleSpotlight(_ activity: NSUserActivity) {
        guard
            let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
            id.hasPrefix("paseo-agent:"),
            let entry = AgentDirectory.load().agents.first(where: {
                AgentDirectory.spotlightID(for: $0.id) == id
            })
        else { return }
        routeDeepLink(.agent(serverID: entry.hostServerID, agentID: entry.id))
    }

    /// The daemon's shown name for the password title (`Password for {{host}}`, en.ts:1837).
    private func displayName(for offer: ConnectionOffer) -> String {
        model.savedHosts.allHosts.first { $0.serverID == offer.serverID }?.label ?? offer.serverID
    }

    /// A scanned/pasted payload: parse it (never log it), then confirm unless the link
    /// matches a saved host exactly (upstream: resolve true without asking).
    private func stagePairing(_ payload: String) {
        do {
            stagePairing(try ConnectionOffer(link: payload))
        } catch {
            pairingSheet = .paste(error: "That link doesn't look right.")
        }
    }

    /// The same path for an offer that arrived as a `paseo://` URL (M20): a pairing link is a
    /// credential, so it goes through R18's confirmation sheet and pins logic unchanged.
    private func stagePairing(_ offer: ConnectionOffer) {
        if let kind = HostConfirmation.confirmationKind(
            offer: offer, savedHosts: model.savedHosts.allHosts)
        {
            // Swap the sheet's content (same sheet, no dismiss/present race).
            pairingSheet = .confirm(PendingPairing(offer: offer, kind: kind))
        } else {
            let pending = PendingPairing(offer: offer, kind: .newHost)
            // Scan and paste keep their own sheet up; its `isAttempting` shows the wait in
            // place. A direct link with no sheet gets a minimal connecting surface so the
            // wait is never invisible.
            if pairingSheet == nil {
                pairingSheet = .connecting(pending)
            }
            attemptPairing(pending, password: nil, fromPassword: false)
        }
    }

    // MARK: Deep links (M20)

    /// One link from the system. Malformed and unknown links are ignored; credential links go
    /// to the pairing flow; navigation links resolve a saved host (asking when the link names
    /// none and several are saved); known-but-unsupported routes get a plain message.
    private func handleDeepLink(_ url: URL) {
        guard let link = DeepLink(url: url) else { return }
        switch link {
        case .offer(let offer):
            stagePairing(offer)
        case .welcome:
            openWelcome()
        case .unsupported:
            deepLinkMessage = DeepLinkNotice(message: "This link isn't supported on this device.")
        case .agent, .workspace, .host, .openProject, .newAgent,
            .schedules, .sessions, .settings, .newWorkspace:
            routeDeepLink(link)
        }
    }

    /// `/welcome` is onboarding, not a host-scoped page. Before a host exists it forces the
    /// welcome screen up; once connected, it goes through the same additive add-host path as the
    /// sidebar's Add connection row (`addHost()`), which keeps the live shell up underneath.
    private func openWelcome() {
        if case .connected = model.phase {
            model.addHost()
        } else if model.savedHostsSnapshot.isEmpty {
            // With saved hosts the connect form (their list) is this app's welcome screen.
            welcomeRequested = true
        }
    }

    private func routeDeepLink(_ link: DeepLink) {
        guard let resolution = DeepLinkRouter.resolveHost(
            for: link, savedHosts: savedDeepLinkHosts)
        else { return }
        switch resolution {
        case .target(let host):
            openDeepLink(link, on: host)
        case .chooseHost(let hosts):
            pairingSheet = .chooseHost(HostChoice(link: link, hosts: hosts))
        case .unknownHost:
            // Upstream `host.daemon.picker.notFound` (en.ts:2899).
            deepLinkMessage = DeepLinkNotice(message: "Host not found")
        case .noHosts:
            // Upstream `agentPanel.unavailable.addHost` (en.ts:268).
            deepLinkMessage = DeepLinkNotice(
                message:
                    "Add the host in Settings or open an agent on a configured server to continue.")
        }
    }

    private var savedDeepLinkHosts: [DeepLinkHost] {
        // M20b: a direct host stores the daemon id it learned on its first connect, so the
        // live session's `server_info` is no longer needed as a special case here.
        model.savedHosts.allHosts.map { saved in
            DeepLinkHost(saved: saved, isCurrent: saved.id == model.connectedHostID)
        }
    }

    /// Hand the link to the shell once its host is the connected one. A different saved host
    /// is connected first (one host at a time), then the link routes; a failed connect leaves
    /// the connect screen with its own inline error.
    private func openDeepLink(_ link: DeepLink, on host: DeepLinkHost) {
        if model.connectedHostID == host.id {
            deepLinkTarget = link
            return
        }
        Task {
            await model.connectToSaved(host.id)
            // A cold launch may still be connecting to the previous host; never route a link
            // into a shell that belongs to a different daemon.
            guard model.connectedHostID == host.id, case .connected = model.phase else { return }
            deepLinkTarget = link
        }
    }

    /// One attempt at a time (S1): the token disables Connect and admits only its own
    /// completion; a newer attempt supersedes an older one (upstream cancels the older
    /// question, host-confirmation.ts ask()).
    private func attemptPairing(_ pending: PendingPairing, password: String?, fromPassword: Bool) {
        guard pairingAttempt == nil else { return }
        let attempt = UUID()
        pairingAttempt = attempt
        Task {
            let outcome = await model.connectRelay(offer: pending.offer, password: password)
            guard pairingAttempt == attempt else { return }
            pairingAttempt = nil
            // The person closed the sheet while it was connecting: the attempt is no longer
            // theirs to report, so never resurrect a sheet over what they moved on to.
            guard pairingSheet != nil else { return }
            switch outcome {
            case .connected:
                Haptics.success()
                pairingSheet = nil
            case .passwordRequired:
                // S2: after a submitted password, come back fresh; "Wrong password." matches
                // the daemon-reason mapping in AppModel.describe (one wording, N8). Reuse the
                // same pending so the sheet updates in place (keeps the keyboard up); its
                // `onChange` clears the field when an error arrives.
                let error = fromPassword ? "Wrong password." : nil
                if error != nil { Haptics.failure() }
                pairingSheet = .password(pending, error: error)
            case .failed(let message):
                // S6: connect failures land back on the paste sheet, error visible.
                Haptics.failure()
                pairingSheet = .paste(error: message)
            }
        }
    }

}
