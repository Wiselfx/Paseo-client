import Foundation
import Observation
import PaseoStore
import PaseoUI
import UIKit
import WidgetKit

/// App-level state: which daemon, how to log in, and the live session once connected.
/// The only place that creates a `DaemonConnection`.
@MainActor @Observable
final class AppModel {
    enum Phase {
        case setup(ConnectView.Status)
        case connected(HostSession)
    }

    var host: String { didSet { defaults.set(host, forKey: Keys.host) } }
    var port: String { didSet { defaults.set(port, forKey: Keys.port) } }
    /// Persisted through the per-host Keychain entry on a successful connect only.
    var password: String
    var useTLS: Bool { didSet { defaults.set(useTLS, forKey: Keys.useTLS) } }
    /// Persisted credential-free (`ConnectionURI.storable`): a `tcp://…?password=…` query item
    /// and a pairing link are never written to defaults. The password itself is Keychain-only.
    var connectionURI: String {
        didSet { defaults.set(ConnectionURI.storable(connectionURI), forKey: Keys.connectionURI) }
    }
    /// Which direct-connection input Connect reads (upstream 96fee23fbd). Persisted so the screen
    /// reopens in the mode the user left it in.
    var directConnectionMode: DirectConnectionInput.Mode {
        didSet { defaults.set(directConnectionMode.rawValue, forKey: Keys.directConnectionMode) }
    }
    /// URI mode has no password field, so a password rejection opens an inline "Password for
    /// {host}" prompt (upstream 96fee23fbd). Nil until a host asks; never persisted.
    var uriPrompt: DirectConnectionInput.PasswordPrompt?
    /// The prompt's secure-field text. A writable computed property so the field binds without a
    /// closure binding; the prompt's host comes from `uriPromptHost` below.
    var uriPromptPassword: String {
        get { uriPrompt?.password ?? "" }
        set { uriPrompt?.password = newValue }
    }
    /// Non-nil while the inline prompt is up; shows in URI mode only.
    var uriPromptHost: String? { uriPrompt?.host }
    private(set) var phase: Phase = .setup(.idle)

    /// Saved daemons (labels, URLs; passwords live per-host in the Keychain).
    let savedHosts = SavedHosts()
    /// Relay pins (UserDefaults) + Keychain secrets (R17). One per app, owned here.
    let pins = RelayHostPins(store: UserDefaultsRelayPinStore())
    let relaySecrets = SavedHostRelaySecrets()
    /// A saved relay host rejected its stored password (S3): RootView asks for the new one
    /// through the same password sheet the pairing flow uses. Set by `performConnect`,
    /// cleared by RootView once it presents the sheet.
    var relayPasswordRequest: RelayPasswordRequest?

    /// One saved host's password rejection. `Identifiable` (fresh id per instance, so the
    /// sheet re-presents) and `Equatable` by identity — tuples are never Equatable, which
    /// is what `.onChange(of:)` needs.
    struct RelayPasswordRequest: Identifiable, Equatable {
        let id = UUID()
        let offer: ConnectionOffer
        let savedID: UUID
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }
    /// Injected by the composition root so the sidebar footer and Settings → Hosts can switch.
    let hostContext = HostSwitchContext()
    /// Every connected daemon. The shell renders `fleet.primary`; the All-hosts sidebar lists
    /// the rest. With one saved host this holds exactly one session and every path is unchanged.
    let fleet = HostFleet()
    /// A link the All-hosts sidebar wants the shell to route after it changes primary.
    var pendingDeepLink: DeepLink?
    /// A failed switch/add-host connect, shown by RootView while the current shell stays up.
    var hostConnectFailure: HostConnectFailure?
    /// Hands drained attention intents to the app's notification layer. Set once at launch by
    /// `PaseoClientApp`, like the permission handlers; nil in previews and tests.
    var deliverAttention: (@MainActor ([AttentionIntent]) async -> Void)?
    /// The scene's foreground state. Background hosts mirror it so their presence heartbeat and
    /// sound cues follow the app even though only the primary's shell is rendered.
    private(set) var appIsVisible = true

    /// One failed connection attempt for the alert. `Identifiable` so a repeated failure presents.
    struct HostConnectFailure: Identifiable {
        let id = UUID()
        let message: String
    }
    /// Published snapshot for SwiftUI (phase and forms are observed directly).
    private(set) var savedHostsSnapshot: [HostSwitchEntry] = []
    /// Cold launch to a saved host, from `start()` until that connect settles. `RootView` shows
    /// the shell skeleton for it instead of the connect form (R11 §1).
    private(set) var launchConnecting = false
    /// One `start()` per app, however often the root re-appears.
    private(set) var hasStarted = false

    private let defaults = UserDefaults.standard
    /// The primary host's connection. Every connected host's connection is kept in `connections`.
    private var connection: DaemonConnection?
    /// One socket per saved host, so the fleet can disconnect everything it owns.
    private var connections: [UUID: DaemonConnection] = [:]
    /// One drain task per live host the shell is not rendering. The rendered host's delivery
    /// lives in `HostShellView`; without these, a background host's queued intents would never
    /// leave its `AttentionCenter`, and its presence heartbeat would never start.
    private var backgroundSessionServices: [UUID: BackgroundSessionServices] = [:]
    /// A background host's delivery task plus the session it drains, so a detach can stop the
    /// presence heartbeat even after the fleet has dropped the session.
    private struct BackgroundSessionServices {
        let session: HostSession
        let task: Task<Void, Never>
    }
    /// Saved hosts whose background connect is in flight.
    private var connectingHostIDs: Set<UUID> = []
    /// The in-flight background connect per saved host, with a token so a cancelled attempt that
    /// resumes late cannot clear the bookkeeping of a newer one for the same host.
    private var backgroundTasks: [UUID: (token: UUID, task: Task<Void, Never>)] = [:]
    /// Bumped by `disconnect()`. A background connect started before it must discard its socket
    /// when it resumes, even if its task could not be cancelled while awaiting the handshake.
    private var connectionGeneration = 0
    private let clientId: String
    /// The device name another client's connected-clients card shows for this one (upstream sends
    /// `Constants.deviceName` in `hello.clientInfo.name`).
    private var deviceName: String? {
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
    /// The saved-host entry this session is connected to (nil in legacy flows until a connect
    /// succeeds).
    private var currentHostID: UUID?

    /// Settings-only sessions for saved hosts that are not the connected one (ST13). Settings
    /// must be able to read and edit any saved host's config without switching the workspace's
    /// connection, so each such host gets an auxiliary connection that lives only for those
    /// pages. Keyed by saved-host id; closed when the host is forgotten, becomes the live host,
    /// or the app disconnects.
    private var settingsSessions: [UUID: (connection: DaemonConnection, session: HostSession)] = [:]
    /// Sessions still connecting, one per host. A fast picker change cancels and restarts the
    /// view's prepare task; both callers await the same connection instead of opening a second
    /// socket for one host. The token lets a task only clear its own slot, never a newer one.
    private var settingsSessionTasks: [UUID: (token: UUID, task: Task<HostSession?, Never>)] = [:]

    private enum Keys {
        static let host = "daemon.host"
        static let port = "daemon.port"
        static let useTLS = "daemon.useTLS"
        static let connectionURI = "daemon.connectionURI"
        static let directConnectionMode = "daemon.directConnectionMode"
        static let clientId = "client.id"
        static let passwordAccount = "daemon-password"
        /// Set on the first successful connection; gates the first-run welcome screen.
        static let welcomeCompleted = "paseo.welcome.completed"
    }

    init() {
        host = defaults.string(forKey: Keys.host) ?? ""
        port = defaults.string(forKey: Keys.port) ?? "6767"
        useTLS = defaults.bool(forKey: Keys.useTLS)
        // Scrub any credential a pre-fix build may already have persisted here.
        let storedURI = defaults.string(forKey: Keys.connectionURI) ?? ""
        let cleanedURI = ConnectionURI.storable(storedURI)
        connectionURI = cleanedURI
        if cleanedURI != storedURI {
            defaults.set(cleanedURI, forKey: Keys.connectionURI)
        }
        // Migration from the Advanced field: a stored URI means the user was using it. Otherwise
        // Direct opens in Form mode, upstream's default.
        directConnectionMode =
            defaults.string(forKey: Keys.directConnectionMode)
            .flatMap(DirectConnectionInput.Mode.init(rawValue:))
            ?? (cleanedURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .form : .uri)
        // The Keychain read, the legacy-host migration, the host refresh and the first connect
        // are all deferred to `start()` (R11 §1): the first frame must not wait on them.
        password = ""
        if let id = defaults.string(forKey: Keys.clientId) {
            clientId = id
        } else {
            clientId = "ios-" + UUID().uuidString.lowercased()
            defaults.set(clientId, forKey: Keys.clientId)
        }
        wireHostContext()
    }

    /// The shell skeleton instead of the connect form (R11 §1): while a saved host connects, and
    /// on the frames between mount and `.task`. `savedHosts` is loaded in `init`, so the first
    /// frame can already answer.
    var showsLaunchSkeleton: Bool {
        launchConnecting || (savedHosts.mostRecent != nil && !hasStarted)
    }

    /// The expensive half of launch, run once from `RootView`'s `.task`: the saved password, the
    /// pre-M1b host migration, the host snapshot and the first connect (R11 §1).
    ///
    /// Behaviour is the init's old sequence unchanged — Keychain, then migration, then the
    /// snapshot, then the connect — so the saved host and its password migrate exactly as before.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        password = Keychain.read(account: Keys.passwordAccount) ?? ""
        migrateLegacyHostIfNeeded()
        refreshHostContext()
        // After the migration, so a legacy host the migration created gets the skeleton too. No
        // suspension point since `hasStarted`, so the flag is set before any frame is drawn.
        launchConnecting = savedHosts.mostRecent != nil
        if let last = savedHosts.mostRecent {
            // Startup: straight to the last host. On failure the connect screen shows with this
            // host preselected and the error inline.
            await connectToSaved(last.id)
        } else if !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await connect()
        }
        launchConnecting = false
        startBackgroundConnects()
    }

    // MARK: Connecting

    /// What the direct form's fields resolve to.
    private enum DirectConnectPlan {
        case endpoint(DaemonEndpoint, label: String, passwordToSave: String?)
        /// A pairing link: the form hands it to the pairing flow, never dials it here.
        case relay
        case failure(String)
    }

    /// Connect reads only the visible mode (upstream 96fee23fbd): the form fields in Form mode,
    /// the URI field in URI mode. A hidden mode's leftover values are never dialed.
    private func directConnectPlan() -> DirectConnectPlan {
        switch directConnectionMode {
        case .form:
            let credential = password.isEmpty ? nil : Credential.password(password)
            let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedHost.isEmpty,
                let portNumber = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)),
                (1...65535).contains(portNumber),
                let built = DaemonEndpoint(
                    host: trimmedHost, port: portNumber, useTLS: useTLS, credential: credential)
            else { return .failure("That host or port doesn't look right.") }
            return .endpoint(built, label: trimmedHost, passwordToSave: nil)
        case .uri:
            switch ConnectionURI.parse(connectionURI) {
            case .empty:
                return .failure("Connection URI is required.")
            case .relay:
                return .relay
            case .invalid(let message):
                return .failure(message)
            case .valid(let parsed):
                // The URI carries a password in `?password=`; a host that rejected it opens the
                // inline prompt, and the password typed there overrides it on the next Connect.
                let promptPassword = uriPrompt?.password
                let override = (promptPassword?.isEmpty == false) ? promptPassword : nil
                let resolvedPassword = override ?? parsed.password
                let credential = resolvedPassword.map { Credential.password($0) }
                // URI mode has no form password: "" records explicitly that there is none, so a
                // stale Form-mode password is never saved for this host.
                return .endpoint(
                    DaemonEndpoint(url: parsed.url, credential: credential),
                    label: parsed.displayHost, passwordToSave: resolvedPassword ?? "")
            }
        }
    }

    /// A URI-mode rejection for a password opens the inline prompt, keeping any password the
    /// user already typed there so they can correct it (upstream `promptForPassword` is
    /// idempotent). Other failures are left to the ordinary inline error.
    private func promptForURIPasswordIfRejected(_ failure: ConnectionError?) {
        guard directConnectionMode == .uri, uriPrompt == nil, let failure,
            case .rejected(let reason) = failure,
            reason == "password_required" || reason == "incorrect_password"
        else { return }
        if let prompt = DirectConnectionInput.uri(.init(uri: connectionURI)).promptingForPassword()
            .passwordPrompt
        {
            uriPrompt = prompt
        }
    }

    /// A successful direct connect has no prompt left to show. The URI text is only cleared
    /// when it itself carried the secret; a prompt-typed password leaves the address in place.
    private func clearURIPromptAfterConnect(passwordToSave: String?) {
        uriPrompt = nil
        guard passwordToSave != nil, case .valid(let parsed) = ConnectionURI.parse(connectionURI),
            parsed.password != nil
        else { return }
        connectionURI = ""
    }

    /// Direct form: host/port/TLS, or the Advanced URI when filled.
    func connect() async {
        switch directConnectPlan() {
        case .relay:
            // The connect screen hands a pairing link to the pairing sheet; `connect()` only
            // ever dials a direct endpoint. A link restored at launch is not dialed either.
            return
        case .failure(let message):
            phase = .setup(.failed(message))
        case .endpoint(let endpoint, let defaultLabel, let passwordToSave):
            let failure = await performConnect(
                endpoint: endpoint, defaultLabel: defaultLabel, existingSavedID: nil,
                passwordToSave: passwordToSave)
            if failure == nil {
                clearURIPromptAfterConnect(passwordToSave: passwordToSave)
            } else {
                promptForURIPasswordIfRejected(failure)
            }
        }
    }

    /// The direct form over a live shell (Settings → Hosts → Add host, Host detail → Add route).
    /// The shell and every connected host stay up; a failure is reported to the sheet instead of
    /// replacing the screen, and a success attaches the host additively (its route merges into
    /// an existing saved row for the same daemon).
    func connectAddedHost() async {
        addHostStatus = .connecting
        switch directConnectPlan() {
        case .relay:
            // The sheet's Advanced field routes pairing links through its `onRelayLink`.
            addHostStatus = .idle
        case .failure(let message):
            addHostStatus = .failed(message)
        case .endpoint(let endpoint, let defaultLabel, let passwordToSave):
            let failure = await performConnect(
                endpoint: endpoint, defaultLabel: defaultLabel, existingSavedID: nil,
                passwordToSave: passwordToSave, additive: true)
            if let failure {
                addHostStatus = .failed(Self.describe(failure))
                promptForURIPasswordIfRejected(failure)
            } else {
                clearURIPromptAfterConnect(passwordToSave: passwordToSave)
                addHostStatus = .idle
                addHostDirectRequested = false
            }
        }
    }

    /// A tap on a saved host: reuse its live session, or connect it and preselect its details.
    func connectToSaved(_ id: UUID) async {
        if let session = fleet.session(for: id) {
            // Activate whenever the shell is not already on this session. A removed current host
            // leaves `currentHostID` nil while a background connect can make this host primary;
            // comparing only `primaryHostID` would then keep the removed session on screen.
            if currentHostID != id || fleet.primaryHostID != id {
                activateFleetHost(id, session: session)
            }
            return
        }
        guard let saved = savedHosts.host(id) else {
            phase = .setup(.failed("That host is not saved anymore."))
            refreshHostContext()
            return
        }
        if saved.isRelay {
            guard let offer = Self.relayOffer(for: saved) else {
                phase = .setup(.failed("That host's saved relay link is not valid."))
                return
            }
            do {
                let endpoint = try offer.makeEndpoint(secrets: relaySecrets, pins: pins)
                await performConnect(
                    endpoint: endpoint, defaultLabel: saved.label, existingSavedID: id,
                    relayOffer: offer,
                    passwordToSave: relaySecrets.password(serverID: offer.serverID))
            } catch {
                phase = .setup(.failed(Self.describeRelayFailure(error)))
            }
            return
        }
        guard case .valid(let parsed) = ConnectionURI.parse(saved.url) else {
            phase = .setup(.failed("That host's saved address is not valid."))
            return
        }
        host = parsed.host
        port = String(parsed.port)
        useTLS = parsed.isTLS
        connectionURI = ""
        password = SavedHosts.readPassword(id)
        let credential = password.isEmpty ? nil : Credential.password(password)
        let endpoint = DaemonEndpoint(url: parsed.url, credential: credential)
        await performConnect(endpoint: endpoint, defaultLabel: saved.label, existingSavedID: id)
    }

    /// Rebuilds the validated offer a saved relay host was paired with. The public key comes
    /// back as base64 (it is not a secret); a corrupt saved entry is not a link we can use.
    static func relayOffer(for saved: SavedHost) -> ConnectionOffer? {
        guard let serverID = saved.serverID, let keyB64 = saved.daemonPublicKeyB64,
            let endpoint = saved.relayEndpoint, let useTLS = saved.relayUseTLS,
            let key = try? ConnectionOffer.decodePublicKey(keyB64)
        else { return nil }
        return ConnectionOffer(
            serverID: serverID, daemonPublicKeyB64: keyB64, daemonPublicKey: key,
            relayEndpoint: endpoint, relayUseTLS: useTLS)
    }

    /// What a pairing attempt concluded. `.passwordRequired` means the daemon answered the
    /// (encrypted) hello with a password rejection — the only moment the app asks for one.
    enum RelayConnectOutcome {
        case connected
        case passwordRequired
        case failed(String)
    }

    /// Approving a changed daemon key is recorded only by a successful connect: `performConnect`
    /// calls `pins.replaceIdentity` for a changed key (record + clear the password saved for the
    /// old key, upstream 0b5b9b5111 `identityReplaced`). Nothing is replaced before the attempt,
    /// so a failed connect or a cancelled password prompt leaves the saved host unchanged.
    ///
    /// Pairs a scanned/pasted link: connects the relay endpoint for `offer`, optionally
    /// with a password the user just typed. On success the host is saved (keyed on daemon
    /// identity), the password kept in the Keychain, and the pin recorded. On a password
    /// rejection nothing is saved and the session is torn down.
    func connectRelay(offer: ConnectionOffer, password: String?) async -> RelayConnectOutcome {
        let endpoint: DaemonEndpoint
        do {
            // A changed key is approved with "Replace host identity": the old key's saved
            // password must not be offered to the daemon holding the new key. The pin and the
            // saved password are replaced only after a successful connect (performConnect's
            // `record`), so a failure or a cancelled password prompt leaves them untouched.
            endpoint = try offer.makeEndpoint(
                secrets: relaySecrets, pins: pins, password: password,
                useSavedPassword: !pins.wouldChangeKey(for: offer))
        } catch {
            return .failed(Self.describeRelayFailure(error))
        }
        let failure = await performConnect(
            endpoint: endpoint, defaultLabel: offer.serverID, existingSavedID: nil,
            relayOffer: offer, passwordToSave: password?.isEmpty == false ? password : offer.password)
        guard let failure else { return .connected }
        if case .rejected(let reason) = failure,
            reason == "password_required" || reason == "incorrect_password"
        {
            // The attempt's socket is already closed by `performConnect`; a connected host on
            // screen stays up under the password sheet (SA47).
            if fleet.primary == nil {
                connection = nil
                phase = .setup(.idle)
            }
            return .passwordRequired
        }
        return .failed(Self.describe(failure))
    }

    /// A bad endpoint build or a bent saved entry; plain words, same as connect failures.
    static func describeRelayFailure(_ error: Error) -> String {
        "That pairing link doesn't look right."
    }

    @discardableResult
    private func performConnect(
        endpoint: DaemonEndpoint, defaultLabel: String, existingSavedID: UUID?,
        relayOffer: ConnectionOffer? = nil, passwordToSave: String? = nil, additive: Bool = false
    ) async -> ConnectionError? {
        // A failed switch or add-host attempt must put the live shell back, not strand the app on
        // the connect screen. Capture what was on screen before the attempt.
        let previousPrimary = fleet.primary
        let previousHostID = fleet.primaryHostID
        // The shell is replaced (or restored) by the time this returns, so the background hosts'
        // delivery and presence set is recomputed exactly once for the new rendered session.
        defer { syncBackgroundSessionServices() }
        // An additive attempt (Settings → Add host) keeps the shell mounted while it dials.
        if !additive {
            phase = .setup(.connecting)
            directoryWatch?.cancel()
        }
        let connection = DaemonConnection(
            endpoint: endpoint, clientId: clientId, appVersion: Self.appVersion,
            clientName: deviceName)
        do {
            let serverInfo = try await connection.connect()
            // Before the upsert rewrites ids (a direct row can merge into its relay row), close
            // any settings-only socket for this daemon or the row being connected. Otherwise the
            // same daemon stays open twice: once as the live session, once as Settings' auxiliary
            // one, under the same client id.
            closeSettingsSessions(forDaemon: relayOffer?.serverID ?? serverInfo.serverId)
            if let existingSavedID { closeSettingsSession(for: existingSavedID) }
            let savedID: UUID
            if let relayOffer {
                // S4: a changed daemon key must not inherit the old key's password.
                // `replaceIdentity` is the shipped path for an approved change: it records the
                // new pin and clears the password saved for the old key. An unchanged key just
                // refreshes the pin.
                if pins.wouldChangeKey(for: relayOffer) {
                    pins.replaceIdentity(relayOffer, secrets: relaySecrets)
                } else {
                    pins.record(relayOffer)
                }
                // Saved before the upsert: a direct row for this daemon merges into the relay
                // row there and moves its password only into an account that has none, so the
                // typed password must already be in place and nothing may erase it afterwards.
                relaySecrets.savePassword(passwordToSave ?? "", serverID: relayOffer.serverID)
                savedID = try savedHosts.markConnected(
                    offer: relayOffer, preferredLabel: defaultLabel, id: existingSavedID)
            } else {
                // A credential the URI carried (tcp://…?password=…) wins over the form field.
                let directPassword = passwordToSave ?? password
                savedID = savedHosts.markConnected(
                    url: endpoint.url, preferredLabel: defaultLabel, id: existingSavedID,
                    daemonServerID: serverInfo.serverId)
                if let merged = savedHosts.host(savedID), let relayServerID = merged.serverID {
                    // The direct row merged into a relay row (L2): a relay host reads its password
                    // from the relay account, and an existing one is never overwritten.
                    if !directPassword.isEmpty,
                        relaySecrets.password(serverID: relayServerID) == nil
                    {
                        relaySecrets.savePassword(directPassword, serverID: relayServerID)
                    }
                } else {
                    SavedHosts.savePassword(directPassword, for: savedID)
                }
            }
            // The host becoming live (a switch from Settings → Hosts, a deep link or a
            // reconnect after removing the current host) must not keep an auxiliary socket
            // open for the same daemon.
            closeSettingsSessions(duplicating: savedID)
            self.connection = connection
            // A reconnect to the same saved host replaces its old socket; every other host stays.
            if let old = connections[savedID], old !== connection { old.disconnect() }
            connections[savedID] = connection
            let session = HostSession(client: connection)
            fleet.attach(
                session, id: savedID, label: savedHosts.host(savedID)?.label ?? defaultLabel,
                serverID: serverInfo.serverId, asPrimary: true,
                appearance: savedHosts.host(savedID)?.appearance ?? .init())
            currentHostID = savedID
            reconcileFleet()
            refreshHostContext()
            // First successful connection completes the first-run welcome.
            defaults.set(true, forKey: Keys.welcomeCompleted)
            phase = .connected(session)
            watchAgentDirectory(session: session)
            await session.start()
            startBackgroundConnects()
            return nil
        } catch let error as ConnectionError {
            connection.disconnect()
            // S3: a saved relay host rejecting its stored password reroutes into the
            // password sheet (RootView reads relayPasswordRequest), not a dead-end failure.
            // Saved host only: the pairing path (existingSavedID == nil) gets its own
            // prompt from connectRelay's .passwordRequired, so re-review N5 doesn't double-fire.
            if let relayOffer, let savedID = existingSavedID,
                case .rejected(let reason) = error,
                reason == "password_required" || reason == "incorrect_password"
            {
                relayPasswordRequest = RelayPasswordRequest(offer: relayOffer, savedID: savedID)
                restorePrimary(previousPrimary, hostID: previousHostID)
                if !additive, fleet.primary == nil { phase = .setup(.idle) }
                return error
            }
            restorePrimary(
                previousPrimary, hostID: previousHostID,
                failure: additive ? nil : Self.describe(error))
            return error
        } catch {
            connection.disconnect()
            restorePrimary(
                previousPrimary, hostID: previousHostID,
                failure: additive ? nil : error.localizedDescription)
            return .transport(error.localizedDescription)
        }
    }

    /// Puts the live shell back after a failed connect, or shows the connect failure when there
    /// was nothing to return to.
    private func restorePrimary(
        _ session: HostSession?, hostID: UUID?, failure: String? = nil
    ) {
        guard let session, let hostID else {
            phase = .setup(.failed(failure ?? "Couldn't connect."))
            return
        }
        currentHostID = hostID
        phase = .connected(session)
        watchAgentDirectory(session: session)
        if let failure { hostConnectFailure = HostConnectFailure(message: failure) }
    }

    // MARK: Session lifecycle

    func disconnect() {
        connectionGeneration += 1
        for entry in backgroundTasks.values { entry.task.cancel() }
        backgroundTasks.removeAll()
        connectingHostIDs.removeAll()
        directoryWatch?.cancel()
        for id in Array(backgroundSessionServices.keys) { stopBackgroundSessionServices(for: id) }
        closeAllSettingsSessions()
        connection?.disconnect()
        for (_, connection) in connections { connection.disconnect() }
        connections.removeAll()
        connection = nil
        fleet.removeAll()
        currentHostID = nil
        pendingDeepLink = nil
        phase = .setup(.idle)
        refreshHostContext()
    }

    /// "Add host…" / "Add route": additive, from the shell or from Settings. It presents the
    /// connection methods over the live shell; scan/paste already never dropped the session, and
    /// Direct opens the form as its own sheet (`addHostDirectRequested`) instead of tearing the
    /// shell down to reach the connect screen.
    func addHost() {
        addHostRequested = true
    }

    /// RootView shows the add-host methods sheet while true.
    var addHostRequested = false
    /// RootView shows the direct connect form as a sheet over the live shell while true.
    var addHostDirectRequested = false
    /// The additive direct form's status; kept off `phase` so a failure never replaces the shell.
    var addHostStatus: ConnectView.Status = .idle

    /// Switch host: reuse the host's live session when it has one. Only a saved host that has
    /// never connected goes through the connect screen.
    func switchToHost(_ id: UUID) {
        guard id != currentHostID else { return }
        if let session = fleet.session(for: id) {
            activateFleetHost(id, session: session)
        } else {
            Task { await connectToSaved(id) }
        }
    }

    /// Makes an already-connected host the one the shell renders. The other sessions keep
    /// running, their agents stay live, and every one of them reconnects on its own.
    private func activateFleetHost(_ id: UUID, session: HostSession) {
        directoryWatch?.cancel()
        fleet.setPrimary(id)
        connection = connections[id]
        currentHostID = id
        phase = .connected(session)
        watchAgentDirectory(session: session)
        refreshHostContext()
        syncBackgroundSessionServices()
        startBackgroundConnects()
    }

    /// Opens an agent on another host: switch the primary session first, so the composer and
    /// every action belong to the agent's own daemon, then route the existing agent link.
    func openAgent(on hostID: UUID, agentID: String) {
        guard let session = fleet.session(for: hostID) else { return }
        if currentHostID != hostID { activateFleetHost(hostID, session: session) }
        let serverID =
            fleet.host(for: hostID)?.serverID ?? session.serverInfo?.serverId ?? ""
        pendingDeepLink = .agent(serverID: serverID, agentID: agentID)
    }

    /// Nudges every connected host, and retries saved hosts that never connected (a password
    /// rejection or an offline machine is not retried until the next foreground).
    func reconnectHosts() {
        fleet.reconnectAll()
        startBackgroundConnects()
    }

    /// The session Settings should read and write for a saved host (ST13). The connected host
    /// reuses the live session — selecting it in Settings is not a switch — and any other saved
    /// host gets an auxiliary connection opened on demand and cached for the Settings visit.
    ///
    /// Upstream keeps a runtime client per connected host (`useHostRuntimeClient`,
    /// `host-page.tsx:422`); iOS holds one live connection, so the settings-only session is the
    /// equivalent scoped to the pages that need it. It never touches `phase` or `currentHostID`,
    /// so the workspace's host does not change.
    func settingsSession(for id: UUID) async -> HostSession? {
        // A host the fleet already has live (the primary or a background one) owns its socket;
        // Settings reads that session rather than opening a second one for the same daemon.
        if let live = fleet.session(for: id) { return live }
        // A saved host can have more than one row for one daemon (two direct routes, two relay
        // routes). That row is the same daemon as a live session: reuse it rather than opening
        // a second socket with this client id.
        if let serverID = savedHosts.host(id)?.serverID,
            let other = fleet.hosts.first(where: { $0.serverID == serverID }),
            let live = fleet.session(for: other.id)
        {
            return live
        }
        // An open still in flight is the freshest thing we have (it may be between the connect
        // and `start()`), so check it before the cache.
        if let inFlight = settingsSessionTasks[id] {
            return await inFlight.task.value
        }
        if let cached = settingsSessions[id] {
            if case .connected = cached.session.connection { return cached.session }
            // A dropped settings socket (changed password, refused reconnect) is not reusable:
            // close it so the caller opens a fresh one instead of reading a dead session forever.
            closeSettingsSession(for: id)
        }
        guard savedHosts.host(id) != nil else { return nil }
        let token = UUID()
        let task = Task { @MainActor [weak self] () -> HostSession? in
            guard let self else { return nil }
            let session = await self.openSettingsSession(for: id)
            // Only clear our own slot: a newer open for this host may already have replaced it.
            if self.settingsSessionTasks[id]?.token == token {
                self.settingsSessionTasks[id] = nil
            }
            return session
        }
        settingsSessionTasks[id] = (token: token, task: task)
        return await task.value
    }

    /// Opens and caches one host's settings-only session. Runs inside the in-flight task, so a
    /// Settings visit ending mid-connect cancels it before it publishes a socket no screen reads.
    private func openSettingsSession(for id: UUID) async -> HostSession? {
        guard let saved = savedHosts.host(id) else { return nil }
        let endpoint: DaemonEndpoint
        if saved.isRelay {
            guard let offer = Self.relayOffer(for: saved),
                let built = try? offer.makeEndpoint(secrets: relaySecrets, pins: pins)
            else { return nil }
            endpoint = built
        } else {
            guard case .valid(let parsed) = ConnectionURI.parse(saved.url) else { return nil }
            let savedPassword = SavedHosts.readPassword(id)
            endpoint = DaemonEndpoint(
                url: parsed.url,
                credential: savedPassword.isEmpty ? nil : Credential.password(savedPassword))
        }
        let connection = DaemonConnection(
            endpoint: endpoint, clientId: clientId, appVersion: Self.appVersion,
            clientName: deviceName)
        do {
            _ = try await connection.connect()
        } catch {
            connection.disconnect()
            return nil
        }
        // The Settings visit may have ended while the socket was connecting.
        guard !Task.isCancelled else {
            connection.disconnect()
            return nil
        }
        let session = HostSession(client: connection)
        settingsSessions[id] = (connection: connection, session: session)
        await session.start()
        return session
    }

    /// Tears down one host's settings-only session (connected or still connecting). Safe to call
    /// for the live host.
    private func closeSettingsSession(for id: UUID) {
        settingsSessionTasks.removeValue(forKey: id)?.task.cancel()
        settingsSessions.removeValue(forKey: id)?.connection.disconnect()
    }

    /// Closes every settings-only session (Settings dismissed, app disconnect, connect-form flow).
    private func closeAllSettingsSessions() {
        for entry in settingsSessionTasks.values { entry.task.cancel() }
        settingsSessionTasks.removeAll()
        for entry in settingsSessions.values { entry.connection.disconnect() }
        settingsSessions.removeAll()
    }

    /// Closes settings-only sessions that a host becoming live would duplicate (ST13): its own
    /// entry and any other saved row resolving to the same daemon, including one still connecting.
    private func closeSettingsSessions(duplicating savedID: UUID) {
        let serverID = savedHosts.host(savedID)?.serverID
        let ids = Set(settingsSessions.keys).union(settingsSessionTasks.keys)
        for id in ids {
            let sameRow = id == savedID
            let sameDaemon = serverID != nil && savedHosts.host(id)?.serverID == serverID
            if sameRow || sameDaemon { closeSettingsSession(for: id) }
        }
    }

    /// Closes every settings-only session for one daemon identity (ST13), by saved row's known
    /// server id. Used before a connect rewrites saved-row ids, so a row about to merge away is
    /// still matched.
    private func closeSettingsSessions(forDaemon serverID: String?) {
        guard let serverID, !serverID.isEmpty else { return }
        let ids = Set(settingsSessions.keys).union(settingsSessionTasks.keys)
        for id in ids where savedHosts.host(id)?.serverID == serverID {
            closeSettingsSession(for: id)
        }
    }

    /// The saved-host id this session is connected to (nil before the first successful
    /// connect). M20's deep links use it to decide whether a link can route immediately.
    var connectedHostID: UUID? { currentHostID }

    // MARK: Saved hosts

    func forgetSavedHost(_ id: UUID) {
        closeSettingsSession(for: id)
        savedHosts.forget(id)
        SavedHosts.savePassword("", for: id)
        detachFleetHost(id)
        if currentHostID == id { currentHostID = fleet.primaryHostID }
        refreshHostContext()
    }

    /// Disconnects and removes one host. The fleet picks the next primary; the caller decides
    /// whether the shell follows it.
    private func detachFleetHost(_ id: UUID) {
        // A background connect for a host being removed must not attach it later.
        backgroundTasks.removeValue(forKey: id)?.task.cancel()
        connectingHostIDs.remove(id)
        stopBackgroundSessionServices(for: id)
        connections.removeValue(forKey: id)?.disconnect()
        fleet.detach(id)
    }

    /// After any connect, a saved row may have merged into another row for the same daemon (a
    /// direct row folding into its relay row), leaving fleet hosts and sockets no saved row owns.
    /// Upstream keeps one runtime per daemon (`serverId:agentId`), so keep at most one live host
    /// per saved id and per daemon id, drop the rest, and let the shell follow the fleet when its
    /// session was one of the dropped ones.
    private func reconcileFleet() {
        let savedIDs = Set(savedHosts.allHosts.map(\.id))
        for host in fleet.hosts where !savedIDs.contains(host.id) {
            detachFleetHost(host.id)
        }

        // The shell follows the fleet's primary whenever the host it renders is gone (removed,
        // merged away) or it has none. `currentHostID` is nil right after the current host was
        // removed while another host's background connect was in flight, so a nil id must not
        // skip the repair; with nothing connected the shell returns to the connect screen.

        var seenServerIDs: Set<String> = []
        // `orderedHosts` puts the primary first — the connection just made — so the duplicate
        // detached is the stale row, not the session the user is now looking at.
        for host in fleet.orderedHosts {
            guard let serverID = host.serverID ?? fleet.session(for: host.id)?.serverInfo?.serverId
            else { continue }
            if !seenServerIDs.insert(serverID).inserted {
                detachFleetHost(host.id)
            }
        }

        // A merged-away row's socket is not in the fleet any more; close it too.
        for id in Array(connections.keys) where fleet.session(for: id) == nil {
            connections.removeValue(forKey: id)?.disconnect()
        }

        switch HostFleet.shellDecision(
            primaryHostID: fleet.primaryHostID, shellHostID: currentHostID,
            savedHostIDs: savedIDs)
        {
        case .keep:
            break
        case .switchTo(let id):
            guard let session = fleet.session(for: id) else { break }
            currentHostID = id
            connection = connections[id]
            phase = .connected(session)
            watchAgentDirectory(session: session)
            refreshHostContext()
        case .idle:
            // The old Observations task would otherwise retain the removed HostSession.
            directoryWatch?.cancel()
            currentHostID = nil
            connection = nil
            phase = .setup(.idle)
            refreshHostContext()
        }
    }

    /// Danger zone (M16): forgets the saved endpoint + Keychain secret, then if it was the
    /// connected host, switches to another connected host (or connects one) instead of tearing
    /// every other host down.
    func removeHost(_ id: UUID) {
        let wasCurrent = currentHostID == id
        if let saved = savedHosts.host(id), let serverID = saved.serverID {
            pins.forget(serverID: serverID)
            relaySecrets.savePassword("", serverID: serverID)
        }
        forgetSavedHost(id)
        guard wasCurrent else { return }
        if let nextID = fleet.primaryHostID, let next = fleet.session(for: nextID) {
            activateFleetHost(nextID, session: next)
        } else if let other = savedHosts.mostRecent {
            Task { await connectToSaved(other.id) }
        } else {
            disconnect()
        }
    }

    func renameSavedHost(_ id: UUID, label: String) {
        savedHosts.rename(id, label: label)
        fleet.updateHost(id: id, label: label)
        refreshHostContext()
    }

    /// Removes one connection route from a saved host (ST11). Upstream `removeConnection`
    /// removes the host when it was the last route; otherwise the other route stays. Removing
    /// a relay route promotes a merged direct route and carries the relay password to the
    /// host's account so the direct connection can still sign in.
    func removeSavedRoute(_ hostID: UUID, _ routeID: String) {
        guard let saved = savedHosts.host(hostID),
            let route = saved.connections.first(where: { $0.id == routeID })
        else { return }
        guard saved.connections.count > 1 else {
            removeHost(hostID)
            return
        }
        let removingRelay = route.kind == .relay
        let removedLiveRoute = liveRouteID == routeID
        let serverID = saved.serverID
        if removingRelay {
            if SavedHosts.readPassword(hostID).isEmpty, let serverID,
                let relayPassword = relaySecrets.password(serverID: serverID)
            {
                SavedHosts.savePassword(relayPassword, for: hostID)
            }
            if let serverID {
                pins.forget(serverID: serverID)
                relaySecrets.savePassword("", serverID: serverID)
            }
        }
        savedHosts.removeRoute(routeID, from: hostID)
        refreshHostContext()
        // The live socket was on the route just removed. Drop it and dial the route that
        // remains (upstream switches routes without dropping the host), instead of leaving the
        // shell connected through a route that no longer exists. The reuse guard in
        // `connectToSaved` would otherwise see the live session and keep the stale socket.
        if removedLiveRoute, currentHostID == hostID {
            detachFleetHost(hostID)
            connection = nil
            phase = .setup(.connecting)
            refreshHostContext()
            Task { await connectToSaved(hostID) }
        }
    }

    /// The route list's latency (ST11), measured on the live socket. Only the current host's
    /// active route has a socket; every other route answers nil. Upstream `HostRuntime`
    /// measures each saved route's latency, but this client holds one connection at a time.
    private func measureRouteLatency(hostID: UUID, routeID: String) async -> Double? {
        guard hostID == currentHostID, case .connected(let session) = phase else { return nil }
        guard let host = savedHostsSnapshot.first(where: { $0.id == hostID }),
            host.routes.contains(where: { $0.id == routeID && $0.isActive })
        else { return nil }
        return await session.measureLatency()
    }

    private func wireHostContext() {
        hostContext.switchTo = { [weak self] id in self?.switchToHost(id) }
        hostContext.addHost = { [weak self] in self?.addHost() }
        hostContext.forgetHost = { [weak self] id in self?.removeHost(id) }
        hostContext.renameHost = { [weak self] id, label in self?.renameSavedHost(id, label: label) }
        hostContext.hostStatus = { [weak self] id in self?.liveHostStatus(id) ?? .offline }
        hostContext.removeRoute = { [weak self] id, routeID in
            self?.removeSavedRoute(id, routeID)
        }
        hostContext.measureRouteLatency = { [weak self] id, routeID in
            let latency = await self?.measureRouteLatency(hostID: id, routeID: routeID)
            return latency ?? nil
        }
        hostContext.settingsSession = { [weak self] id in
            await self?.settingsSession(for: id)
        }
        hostContext.endSettingsSessions = { [weak self] in self?.closeAllSettingsSessions() }
        hostContext.setHostColor = { [weak self] id, color in
            guard let self else { return }
            self.savedHosts.setColor(id, color: color)
            self.refreshHostContext()
        }
        hostContext.setHostIcon = { [weak self] id, icon in
            guard let self else { return }
            self.savedHosts.setIcon(id, icon: icon)
            self.refreshHostContext()
        }
        hostContext.setHostBadgeDisplay = { [weak self] id, display in
            guard let self else { return }
            self.savedHosts.setBadgeDisplay(id, display: display)
            self.refreshHostContext()
        }
        hostContext.openAgent = { [weak self] hostID, agentID in
            self?.openAgent(on: hostID, agentID: agentID)
        }
        hostContext.reconnectAll = { [weak self] in self?.reconnectHosts() }
    }

    /// The host rows' status dot (SA48). Every host the fleet has live answers with its own
    /// session, so switching or a background connect updates the dot without rebuilding the
    /// saved-host snapshot. Called from a view body through `HostSwitchContext.hostStatus`.
    private func liveHostStatus(_ id: UUID) -> HostConnectionStatus {
        guard let session = fleet.session(for: id) else { return .offline }
        return HostConnectionStatus(session.connection)
    }

    private func refreshHostContext() {
        let entries = savedHosts.entries(current: currentHostID, activeRouteID: liveRouteID)
        hostContext.update(hosts: entries)
        savedHostsSnapshot = entries
        // Keep the fleet's host facts in step with Settings: a new label or appearance shows on
        // the History and Schedules host pickers without reconnecting.
        for saved in savedHosts.allHosts {
            fleet.updateHost(id: saved.id, label: saved.label, appearance: saved.appearance)
        }
    }

    /// The route the live socket uses (ST11). A direct connect to a daemon already paired
    /// through the relay merges into that relay row, so the active route follows the actual
    /// socket, not the row's relay flag.
    private var liveRouteID: String? {
        guard let currentHostID, let connection, let saved = savedHosts.host(currentHostID)
        else { return nil }
        let kind: SavedHostConnection.Kind = connection.endpoint.relay != nil ? .relay : .direct
        return saved.connections.first { $0.kind == kind }?.id
    }

    // MARK: Background hosts (SA47)

    /// Connects every saved host that has no session yet. Called after the primary settles and
    /// after a switch; with one saved host it does nothing, so the single-host launch is
    /// unchanged. Each attempt is independent and never touches the shell or prompts.
    private func startBackgroundConnects() {
        guard fleet.primary != nil, savedHosts.allHosts.count > 1 else { return }
        for saved in savedHosts.allHosts
        where saved.id != currentHostID && fleet.session(for: saved.id) == nil
            // One session per daemon: a second saved row for a daemon that is already live
            // (two direct rows, or a row whose merge has not run yet) must not connect again.
            && !(saved.daemonServerID.map { fleet.hasHost(serverID: $0) } ?? false)
        {
            startBackgroundConnect(saved)
        }
    }

    private func startBackgroundConnect(_ saved: SavedHost) {
        guard !connectingHostIDs.contains(saved.id) else { return }
        connectingHostIDs.insert(saved.id)
        let token = UUID()
        let generation = connectionGeneration
        let task = Task { [weak self] in
            await self?.connectBackgroundHost(saved, generation: generation)
            self?.finishBackgroundConnect(saved.id, token: token)
        }
        backgroundTasks[saved.id] = (token, task)
    }

    /// Clears the in-flight mark only for the attempt that still owns it: a cancelled attempt
    /// that resumes after a newer one started must not erase the newer attempt's bookkeeping.
    private func finishBackgroundConnect(_ id: UUID, token: UUID) {
        guard backgroundTasks[id]?.token == token else { return }
        backgroundTasks[id] = nil
        connectingHostIDs.remove(id)
    }

    /// One socket, one session, no UI. A failure is recorded on the fleet for a status row and
    /// retried on the next foreground; it never replaces the shell and never asks for a password.
    private func connectBackgroundHost(_ saved: SavedHost, generation: Int) async {
        guard !Task.isCancelled, generation == connectionGeneration,
            fleet.session(for: saved.id) == nil
        else { return }
        // Another row for the same daemon is already live: connecting again would attach a
        // second session for one daemon.
        if let serverID = saved.daemonServerID, fleet.hasHost(serverID: serverID) { return }
        guard let prepared = Self.endpoint(for: saved, secrets: relaySecrets, pins: pins)
        else {
            if fleet.session(for: saved.id) == nil, !Task.isCancelled,
                generation == connectionGeneration
            {
                fleet.reportConnectionError(
                    "That host's saved address is not valid.", for: saved.id, label: saved.label)
            }
            return
        }
        let connection = DaemonConnection(
            endpoint: prepared.endpoint, clientId: clientId, appVersion: Self.appVersion,
            clientName: deviceName)
        do {
            let serverInfo = try await connection.connect()
            // The await is the race window: the user may have disconnected, removed the host,
            // or connected another row for the same daemon while this attempt was in flight.
            guard !Task.isCancelled, generation == connectionGeneration,
                savedHosts.host(saved.id) != nil,
                fleet.session(for: saved.id) == nil,
                !fleet.hasHost(serverID: serverInfo.serverId)
            else {
                connection.disconnect()
                return
            }
            // A Settings-only socket for this row or daemon must not stay open beside the
            // session the fleet is about to own.
            closeSettingsSessions(forDaemon: serverInfo.serverId)
            closeSettingsSession(for: saved.id)
            let session = HostSession(client: connection)
            connections[saved.id] = connection
            // A direct row learns its daemon id here too, so deep links resolve a host the user
            // never explicitly switched to.
            savedHosts.learnServerID(saved.id, serverID: serverInfo.serverId)
            fleet.attach(
                session, id: saved.id, label: saved.label, serverID: serverInfo.serverId,
                asPrimary: false, appearance: saved.appearance)
            reconcileFleet()
            await session.start()
            // This host is not the rendered shell: give it its own attention drain and presence.
            syncBackgroundSessionServices()
        } catch let error as ConnectionError {
            connection.disconnect()
            guard !Task.isCancelled, generation == connectionGeneration else { return }
            fleet.reportConnectionError(Self.describe(error), for: saved.id, label: saved.label)
        } catch {
            connection.disconnect()
            guard !Task.isCancelled, generation == connectionGeneration else { return }
            fleet.reportConnectionError(
                error.localizedDescription, for: saved.id, label: saved.label)
        }
    }

    // MARK: Background host delivery and presence (SA47)

    /// Keeps one delivery task and presence heartbeat per live host the shell is not rendering.
    /// The rendered session keeps the shell's `AttentionDelivery` and `startPresence` (focused
    /// agent and scene phase); every other live session gets its own drain and a host-wide,
    /// unfocused heartbeat here.
    private func syncBackgroundSessionServices() {
        let renderedID: UUID? = {
            if case .connected = phase { return currentHostID }
            return nil
        }()
        for id in Array(backgroundSessionServices.keys) {
            guard let services = backgroundSessionServices[id] else { continue }
            let isRendered = id == renderedID
            let isLive = fleet.session(for: id) != nil
            guard isRendered || !isLive else { continue }
            backgroundSessionServices[id] = nil
            services.task.cancel()
            // A host that became primary is handed to the shell, which starts its presence with
            // the focused agent; do not stop it here and race that call.
            if !isRendered { services.session.hostSettings.stopPresence() }
        }
        for id in fleet.sessions.keys where id != renderedID {
            guard backgroundSessionServices[id] == nil, let session = fleet.session(for: id)
            else { continue }
            startBackgroundSessionServices(session, id: id)
        }
    }

    private func startBackgroundSessionServices(_ session: HostSession, id: UUID) {
        session.hostSettings.startPresence(focusedAgentId: nil, appVisible: appIsVisible)
        session.attention.setFocusedAgent(nil)
        let task = Task { @MainActor [weak self] in
            let changes = Observations { session.attention.pending.map(\.id) }
            for await _ in changes {
                guard !Task.isCancelled else { return }
                let intents = session.attention.drain()
                guard !intents.isEmpty else { continue }
                // Sound cues are foreground-only, exactly like the rendered shell's delivery.
                if self?.appIsVisible == true {
                    SoundCuePlayer.shared.playCues(for: intents)
                }
                await self?.deliverAttention?(intents)
            }
        }
        backgroundSessionServices[id] = BackgroundSessionServices(session: session, task: task)
    }

    private func stopBackgroundSessionServices(for id: UUID) {
        guard let services = backgroundSessionServices.removeValue(forKey: id) else { return }
        services.task.cancel()
        services.session.hostSettings.stopPresence()
    }

    /// Mirrors the scene phase for hosts the shell does not render. Their presence heartbeat
    /// keeps running while backgrounded (it sends the visibility change), so only the flag moves.
    func setAppIsVisible(_ visible: Bool) {
        guard appIsVisible != visible else { return }
        appIsVisible = visible
        for id in backgroundSessionServices.keys {
            backgroundSessionServices[id]?.session.hostSettings.updateVisibility(visible)
        }
    }

    /// The endpoint a saved host connects with. Relay rows rebuild the validated offer; direct
    /// rows read its per-host Keychain password. Nil means the saved row is unreadable.
    private static func endpoint(
        for saved: SavedHost, secrets: SavedHostRelaySecrets, pins: RelayHostPins
    ) -> (endpoint: DaemonEndpoint, offer: ConnectionOffer?)? {
        if saved.isRelay {
            guard let offer = relayOffer(for: saved),
                let endpoint = try? offer.makeEndpoint(secrets: secrets, pins: pins)
            else { return nil }
            return (endpoint, offer)
        }
        guard case .valid(let parsed) = ConnectionURI.parse(saved.url) else { return nil }
        let savedPassword = SavedHosts.readPassword(saved.id)
        let credential = savedPassword.isEmpty ? nil : Credential.password(savedPassword)
        return (DaemonEndpoint(url: parsed.url, credential: credential), nil)
    }

    /// Pre-M1b versions kept one global host/port/password; adopt them as the first saved host.
    private func migrateLegacyHostIfNeeded() {
        guard savedHosts.hosts.isEmpty, !host.isEmpty else { return }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = "\(useTLS ? "wss" : "ws")://\(trimmedHost):\(trimmedPort)/ws"
        let trimmedPassword = password
        let id = savedHosts.insert(label: trimmedHost, url: url, lastConnectedAt: Date())
        SavedHosts.savePassword(trimmedPassword, for: id)
        Keychain.save("", account: Keys.passwordAccount)
    }

    private static var appVersion: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    static func describe(_ error: ConnectionError) -> String {
        switch error {
        case .rejected(let reason):
            switch reason {
            case "password_required": "This host needs a password."
            case "incorrect_password": "Wrong password."
            case "incompatible_protocol": "This host's version isn't compatible. Update Paseo."
            default: "The host refused the connection (\(reason))."
            }
        case .timeout: "The host didn't answer. Check the address and that it's running."
        case .transport(let message): "Couldn't reach the host: \(message)"
        case .closed(let code, let reason):
            switch code {
            case 4002:
                // Terminal (R17): protected handshake failed — relinking the same way will fail again.
                "The pairing link didn't work. Ask the host to show a new pairing code."
            case 4003:
                "The encrypted connection failed. Check the pairing link and try again."
            default:
                "Connection closed (\(code)) \(reason)"
            }
        case .protocolViolation(let message): "Unexpected reply from the host: \(message)"
        case .rpcError(_, let message):
            message.isEmpty ? "The host refused the request." : message
        case .disconnected: "Disconnected."
        }
    }

    // MARK: Agent directory (Phase D G16)

    /// The last published projection: the write happens only when ids, titles or
    /// attention change — never per stream event, never per snapshot fetch.
    private var lastDirectoryProjection: [AgentDirectoryEntry] = []
    private var lastDirectoryAttention: [String] = []

    /// The latest simple permission request for an agent, plus the daemon server id to answer on.
    /// Backs the notification action provider (G19). The notification's host narrows the search
    /// (agent ids are only unique within a daemon); without one, every connected host is searched
    /// as before, because a background host's notification can still arrive from an older build.
    func latestSimplePermissionRequest(
        for agentId: String, hostServerID: String? = nil
    ) -> (AgentPermissionRequest, String)? {
        let candidates: [(session: HostSession, serverID: String)]
        if let hostServerID, !hostServerID.isEmpty {
            guard let session = fleetSession(forServerID: hostServerID) else { return nil }
            candidates = [(session, hostServerID)]
        } else {
            candidates = fleet.orderedHosts.compactMap { host in
                guard let session = fleet.session(for: host.id) else { return nil }
                let serverID = host.serverID ?? session.serverInfo?.serverId ?? ""
                return serverID.isEmpty ? nil : (session, serverID)
            }
        }
        for candidate in candidates {
            guard candidate.session.agents.contains(where: { $0.id == agentId }) else { continue }
            let store = candidate.session.conversation(for: agentId)
            guard let request = store.pendingPermissions.last(where: {
                PermissionNotificationMapping.actions(for: $0) != nil
            }) else { continue }
            return (request, candidate.serverID)
        }
        return nil
    }

    /// The session that answers for a daemon server id, across every connected host.
    private func fleetSession(forServerID serverID: String) -> HostSession? {
        for host in fleet.orderedHosts {
            guard let session = fleet.session(for: host.id) else { continue }
            if (host.serverID ?? session.serverInfo?.serverId) == serverID { return session }
        }
        return nil
    }

    /// Sends a notification Allow/Deny through the store's permission path (G19):
    /// verifies the request is still pending, sends, and waits up to ~8 s for the
    /// daemon's confirmation (the request leaving `pendingPermissions`) before
    /// reporting success. Records the line, which the transcript shows only
    /// after that confirmation (D8). Answers on the host the request came from, never on
    /// a different daemon; an unknown host is a failure and the coordinator posts "Open".
    func performPermissionAction(_ action: PendingPermissionAction) async -> Bool {
        guard let session = fleetSession(forServerID: action.hostServerID) else { return false }
        let store = session.conversation(for: action.agentId)
        guard let request = store.pendingPermissions.first(where: { $0.id == action.requestId }) else {
            return false
        }
        let response = action.allow
            ? AgentPermissionResponse.allowing(selectedActionId: action.daemonActionId)
            : AgentPermissionResponse.denying(selectedActionId: action.daemonActionId)
        await store.respond(to: action.requestId, with: response)
        let deadline = Date().addingTimeInterval(8)
        while store.pendingPermissions.contains(where: { $0.id == action.requestId }) {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(200))
        }
        store.recordAnsweredPermission(AnsweredPermission(
            id: action.requestId, line: ResolutionLine.text(for: response, request: request)))
        return true
    }

    /// The in-flight directory watch. One per connected session: a new connection, a
    /// disconnect and a re-watch all cancel it, so a replaced session never publishes.
    private var directoryWatch: Task<Void, Never>?

    /// Keeps the intents/Spotlight snapshot with the agent list: one write per
    /// change, off main, through `AgentDirectory` (which diffs Spotlight by id).
    /// `Observations` emits the current value first, then once per change to the
    /// agent ids/titles or the pending attention ids.
    private func watchAgentDirectory(session: HostSession) {
        directoryWatch?.cancel()
        directoryWatch = Task { @MainActor [weak self] in
            let changes = Observations { () -> ([String], [String]) in
                (
                    session.agents.flatMap { [$0.id, $0.title ?? ""] },
                    session.attention.pending.map(\.id)
                )
            }
            for await _ in changes {
                // A late emission from a replaced session must not publish under the
                // new `currentHostID`.
                guard !Task.isCancelled, let self,
                    case .connected(let current) = self.phase, current === session
                else { return }
                await self.publishAgentDirectory(session: session)
                await self.publishGlanceSnapshot(session: session)
            }
        }
    }

    /// The last glance write: at most one per 10 s unless attention changed or
    /// the app backgrounded (G14).
    private var lastGlanceWrite = Date.distantPast
    private var lastGlanceAttention: [String] = []

    /// Writes the widget snapshot (G14): throttled to one write per 10 s, plus
    /// immediate writes on attention changes and on backgrounding. Driven by the
    /// same observation as the directory — never per stream event. Off main, and
    /// a no-op when the App Group container is unavailable (no entitlement).
    func publishGlanceSnapshot(session: HostSession, force: Bool = false) async {
        let attentionIds = session.attention.pending.compactMap(\.agentId)
        let attentionChanged = attentionIds != lastGlanceAttention
        guard force || attentionChanged
            || Date().timeIntervalSince(lastGlanceWrite) >= 10
        else { return }
        lastGlanceWrite = Date()
        lastGlanceAttention = attentionIds
        let showNames = defaults.bool(forKey: PaseoSettingsKeys.showAgentNames)
        // Widgets deep-link with the daemon's server id; without one there is nothing
        // a widget could open, so nothing is written.
        guard let serverID = currentHostID.flatMap({ savedHosts.host($0)?.serverID }),
            !serverID.isEmpty
        else { return }
        let agents = GlanceSnapshot.sortAgents(session.agents.map { agent in
            GlanceSnapshot.Agent(
                id: agent.id,
                title: GlanceSnapshot.redactedTitle(agent.title, showAgentNames: showNames),
                hostServerID: serverID,
                project: agent.workspaceId.flatMap {
                    session.workspaceDirectory.workspace(id: $0)?.projectDisplayName
                },
                provider: agent.provider,
                status: String(describing: agent.status),
                requiresAttention: agent.requiresAttention ?? false,
                attentionReason: agent.attentionReason,
                activeTurnStartedAt: agent.activeTurn?.startedAt.flatMap(PaseoDate.parse),
                pendingPermissionCount: agent.pendingPermissions.count,
                updatedAt: PaseoDate.parse(agent.updatedAt))
        })
        let snapshot = GlanceSnapshot(
            agents: agents, runningCount: session.runningAgentCount, capturedAt: Date(),
            hostDisplayName: showNames
                ? currentHostID.flatMap { savedHosts.host($0)?.label } : nil)
        await Task.detached(priority: .utility) {
            guard
                let container = FileManager.default.containerURL(
                    forSecurityApplicationGroupIdentifier: GlanceSnapshot.appGroupID),
                let url = GlanceSnapshot.fileURL(containerURL: container),
                let data = try? JSONEncoder().encode(snapshot)
            else { return }
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
            // Must equal `AgentsWidget.kind` in the widget extension, which does not link
            // this target.
            WidgetCenter.shared.reloadTimelines(ofKind: "com.wiselfx.paseoclient.agents")
        }.value
    }

    /// Merges by host: only the connected host's entries are replaced, other
    /// hosts' agents and Spotlight items survive a switch. Attention is the
    /// connected host's; stale ids never match the merged list.
    private func publishAgentDirectory(session: HostSession) async {
        let serverID = currentHostID.flatMap { savedHosts.host($0)?.serverID }
        let entries = session.agents.compactMap { agent -> AgentDirectoryEntry? in
            guard let serverID, !serverID.isEmpty else { return nil }
            return AgentDirectoryEntry(
                id: agent.id, title: agent.title ?? "Agent", hostServerID: serverID)
        }
        let attention = session.attention.pending.compactMap(\.agentId)
        guard entries != lastDirectoryProjection || attention != lastDirectoryAttention else {
            return
        }
        lastDirectoryProjection = entries
        lastDirectoryAttention = attention
        var merged = AgentDirectory.load()
        merged.agents.removeAll(where: { $0.hostServerID == serverID })
        merged.agents.append(contentsOf: entries)
        merged.attentionIds = attention
        await AgentDirectory.publish(snapshot: merged)
    }
}
