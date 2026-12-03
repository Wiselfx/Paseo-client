#if canImport(UIKit)
import SwiftUI

/// Where is your daemon, and what's its password. The app does the connecting; this view only
/// collects the details and shows the outcome. Saved hosts come first (tap to connect, swipe to
/// forget, rename), then the direct form in Form or URI mode.
public struct ConnectView: View {
    public enum Status: Equatable {
        case idle
        case connecting
        case failed(String)
    }

    @Binding var host: String
    @Binding var port: String
    @Binding var password: String
    @Binding var useTLS: Bool
    @Binding var connectionURI: String
    /// Which input Connect reads: the form fields or the URI field. The hidden mode keeps no
    /// values (upstream 96fee23fbd).
    @Binding var directConnectionMode: DirectConnectionInput.Mode
    var status: Status
    /// Every saved daemon, most recent first. Provided by the app.
    var hosts: [HostSwitchEntry]
    /// URI mode has no password field, so a host that rejects the connection asks here. Nil
    /// until then (upstream 96fee23fbd); the app owns the prompt so Connect can use it.
    var uriPromptHost: String?
    @Binding var uriPromptPassword: String
    /// Mode edits (and a switch back to Form) replace or clear the app's prompt.
    var onSetURIPrompt: (DirectConnectionInput.PasswordPrompt?) -> Void
    var onConnect: () -> Void
    /// The Advanced field holds a pairing link (`relay://…`, or a URL carrying `#connect=` /
    /// `#offer=`): hand it to the pairing flow, which owns confirmation and the password prompt.
    var onRelayLink: (String) -> Void
    var onConnectSaved: (UUID) -> Void
    var onForgetSaved: (UUID) -> Void
    var onRenameSaved: (UUID, String) -> Void

    @State private var showAddForm: Bool
    @State private var renameTarget: HostSwitchEntry?
    @State private var renameText = ""
    /// Bumped when a rename is saved; drives the confirmation haptic.
    @State private var renameSaveCount = 0
    @State private var forgetTarget: HostSwitchEntry?


    public init(
        host: Binding<String>, port: Binding<String>, password: Binding<String>,
        useTLS: Binding<Bool>, connectionURI: Binding<String>,
        directConnectionMode: Binding<DirectConnectionInput.Mode>, status: Status,
        hosts: [HostSwitchEntry], uriPromptHost: String? = nil,
        uriPromptPassword: Binding<String> = .constant(""),
        onSetURIPrompt: @escaping (DirectConnectionInput.PasswordPrompt?) -> Void = { _ in },
        onConnect: @escaping () -> Void,
        onRelayLink: @escaping (String) -> Void,
        onConnectSaved: @escaping (UUID) -> Void,
        onForgetSaved: @escaping (UUID) -> Void,
        onRenameSaved: @escaping (UUID, String) -> Void,
        /// The additive add-host sheet opens straight on the form even with saved hosts, which
        /// would otherwise start on the saved-host card.
        initiallyShowsDirectForm: Bool = false
    ) {
        _host = host
        _port = port
        _password = password
        _useTLS = useTLS
        _connectionURI = connectionURI
        _directConnectionMode = directConnectionMode
        self.status = status
        self.hosts = hosts
        self.uriPromptHost = uriPromptHost
        _uriPromptPassword = uriPromptPassword
        self.onSetURIPrompt = onSetURIPrompt
        self.onConnect = onConnect
        self.onRelayLink = onRelayLink
        self.onConnectSaved = onConnectSaved
        self.onForgetSaved = onForgetSaved
        self.onRenameSaved = onRenameSaved
        let failed: Bool
        if case .failed = status { failed = true } else { failed = false }
        _showAddForm = State(
            initialValue: hosts.isEmpty || failed || initiallyShowsDirectForm)
    }

    private var connecting: Bool { status == .connecting }
    private var uriState: ConnectionURI.Result { ConnectionURI.parse(connectionURI) }
    private var trimmedHost: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var portNumber: Int? {
        guard let value = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)),
            (1...65535).contains(value)
        else { return nil }
        return value
    }
    private var portError: String? {
        let trimmed = port.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, portNumber == nil else { return nil }
        return "Port must be a number between 1 and 65535."
    }
    private var uriError: String? { ConnectionURI.validationError(connectionURI) }
    private var hostError: String? {
        trimmedHost.contains(" ") ? "The host can't contain spaces." : nil
    }
    /// The visible mode's input. The hidden mode contributes nothing.
    private var directInput: DirectConnectionInput {
        switch directConnectionMode {
        case .form:
            .form(
                .init(host: host, port: port, useTLS: useTLS, password: password))
        case .uri:
            .uri(
                .init(
                    uri: connectionURI,
                    prompt: uriPromptHost.map {
                        .init(host: $0, password: uriPromptPassword)
                    }))
        }
    }
    private var canConnect: Bool {
        guard !connecting else { return false }
        switch directConnectionMode {
        case .form:
            return !trimmedHost.isEmpty && hostError == nil && portNumber != nil
        case .uri:
            switch uriState {
            case .valid, .relay: return true
            case .invalid, .empty: return false
            }
        }
    }

    public var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            // The whole page scrolls, never a box inside it: one host must not need a scroll, and
            // many hosts must not be trapped in a fixed-height frame (E2 §4).
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 18) {
                        VStack(spacing: 6) {
                            Text("Paseo").font(.paseo(.largeTitle))
                            Text("Connect to your host")
                                .font(.paseo(.callout))
                                .foregroundStyle(Palette.secondaryInk)
                        }
                        Group {
                            if showAddForm || hosts.isEmpty {
                                ConnectDirectForm(
                                    host: hostFieldBinding, port: $port, password: $password,
                                    useTLS: $useTLS, connectionURI: uriFieldBinding,
                                    mode: modeBinding,
                                    promptHost: uriPromptHost,
                                    promptPassword: $uriPromptPassword,
                                    showsBackButton: !hosts.isEmpty,
                                    portError: portError, hostError: hostError, uriError: uriError,
                                    canConnect: canConnect,
                                    onBack: { showAddForm = false }, onConnect: submit)
                            } else {
                                SavedHostsCard(
                                    hosts: hosts, connecting: connecting,
                                    onConnect: onConnectSaved,
                                    onRename: { host in
                                        renameText = host.label
                                        renameTarget = host
                                    },
                                    onForget: { forgetTarget = $0 },
                                    onAddHost: { showAddForm = true })
                            }
                        }
                        if case .failed(let message) = status {
                            Text(message)
                                .font(.paseo(.footnote))
                                .foregroundStyle(Palette.failureInk)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .transition(.opacity)
                        }
                        if showAddForm || hosts.isEmpty {
                            ConnectSubmitButton(
                                status: status, canConnect: canConnect, action: submit)
                        }
                        Spacer(minLength: 24)
                        Text(
                            "Use your machine's LAN or Tailscale address. Set a password with `paseo daemon set-password`."
                        )
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.captionInk)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                        .padding(.bottom, 12)
                    }
                    .padding(.top, 12)
                    // Fits: the spacer above pins the hint to the bottom. Doesn't fit: the page
                    // grows and scrolls as one (`.scrollBounceBehavior(.basedOnSize)`).
                    .frame(minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .foregroundStyle(Palette.ink)
        .tint(Palette.ink)
        .onChange(of: status) { _, new in
            // A failed connect lands on the form with that host preselected and Retry in reach.
            if case .failed = new {
                showAddForm = true
            }
        }
        .paseoFeedback(.failure, trigger: status) { _, new in
            if case .failed = new { return true }
            return false
        }
        .paseoFeedback(.light, trigger: renameSaveCount)
        .sheet(item: $renameTarget) { target in
            RenameHostSheet(
                text: $renameText, onSave: { saveRename(target) },
                onClose: { renameTarget = nil })
        }
        .confirmationDialog(
            "Forget \(forgetTarget?.label ?? "this host")?",
            item: $forgetTarget,
            titleVisibility: .visible
        ) { _ in
            Button("Forget host", role: .destructive) {
                if let id = forgetTarget?.id { onForgetSaved(id) }
                forgetTarget = nil
            }
            Button("Cancel", role: .cancel) { forgetTarget = nil }
        } message: { _ in
            Text("The password stored on this device for this host is removed too. The host itself isn't changed.")
        }
    }

    // MARK: Direct connection modes

    // These three bindings are deliberate (`Binding(get:set:)`, not `$` projections). Each edit
    // must be transformed *before* it is written: a pasted URI in Host switches the screen to URI
    // mode and drops the form's values, and a mode switch converts the other mode's storage —
    // including clearing the hidden mode, as upstream's hidden mode keeps none. An `onChange`
    // would see the raw value already stored, and `.switching(to:)` in particular needs the old
    // mode to convert from, so it cannot be expressed as a change handler.

    /// Typing or pasting a URI or pairing link into Host switches to URI mode.
    private var hostFieldBinding: Binding<String> {
        Binding(
            get: { host },
            set: { text in
                switch directInput.editingHost(text) {
                case .form(let form):
                    host = form.host
                case .uri(let input):
                    apply(.uri(input))
                }
            })
    }

    private var uriFieldBinding: Binding<String> {
        Binding(
            get: { connectionURI },
            set: { text in
                if case .uri(let input) = directInput.editingURI(text) {
                    apply(.uri(input))
                }
            })
    }

    private var modeBinding: Binding<DirectConnectionInput.Mode> {
        Binding(
            get: { directConnectionMode },
            set: { mode in
                guard mode != directConnectionMode else { return }
                apply(directInput.switching(to: mode))
            })
    }

    /// Writes one mode's values into the screen's storage; the other mode's values are dropped,
    /// as upstream's hidden mode keeps none.
    private func apply(_ input: DirectConnectionInput) {
        switch input {
        case .form(let form):
            directConnectionMode = .form
            host = form.host
            port = form.port
            useTLS = form.useTLS
            password = form.password
            connectionURI = ""
            onSetURIPrompt(nil)
        case .uri(let uri):
            directConnectionMode = .uri
            connectionURI = uri.uri
            // A host change drops the previous target's prompt; an edit to the same address
            // keeps it (and its typed password) for the retry.
            onSetURIPrompt(uri.prompt)
        }
    }

    /// Connect, unless URI mode holds a pairing link: that one goes to the pairing sheet
    /// (confirmation, password prompt), never to the direct dialer.
    private func submit() {
        if directConnectionMode == .uri, case .relay = uriState {
            onRelayLink(connectionURI.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            onConnect()
        }
    }

    private func saveRename(_ target: HostSwitchEntry) {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onRenameSaved(target.id, trimmed)
        renameSaveCount += 1
        renameTarget = nil
    }
}

extension ConnectView.Status {
    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}
#endif
