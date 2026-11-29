import Foundation
import Observation
import PaseoStore
import PaseoUI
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
    /// Published snapshot for SwiftUI (phase and forms are observed directly).
    private(set) var savedHostsSnapshot: [HostSwitchEntry] = []
    /// Cold launch to a saved host, from `start()` until that connect settles. `RootView` shows
    /// the shell skeleton for it instead of the connect form (R11 §1).
    private(set) var launchConnecting = false
    /// One `start()` per app, however often the root re-appears.
    private(set) var hasStarted = false

    private let defaults = UserDefaults.standard
    private var connection: DaemonConnection?
    private let clientId: String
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
    }

    // MARK: Connecting

    /// Direct form: host/port/TLS, or the Advanced URI when filled.
    func connect() async {
        let result = ConnectionURI.parse(connectionURI)
        let endpoint: DaemonEndpoint
        let defaultLabel: String
        // A `tcp://…?password=…` URI carries its own credential; saved on success.
        var passwordToSave: String?

        switch result {
        case .empty:
            let credential = password.isEmpty ? nil : Credential.password(password)
            let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedHost.isEmpty,
                let portNumber = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)),
                (1...65535).contains(portNumber),
                let built = DaemonEndpoint(
                    host: trimmedHost, port: portNumber, useTLS: useTLS, credential: credential)
            else {
                phase = .setup(.failed("That host or port doesn't look right."))
                return
            }
            endpoint = built
            defaultLabel = trimmedHost
        case .relay:
            // The connect screen hands a pairing link to the pairing sheet; `connect()` only
            // ever dials a direct endpoint. A link restored at launch is not dialed either.
            return
        case .invalid(let message):
            phase = .setup(.failed(message))
            return
        case .valid(let parsed):
            // A password in the URI overrides the field, the same way the URI overrides host,
            // port and TLS while filled.
            let effectivePassword = parsed.password ?? password
            let credential =
                effectivePassword.isEmpty ? nil : Credential.password(effectivePassword)
            passwordToSave = parsed.password
            endpoint = DaemonEndpoint(url: parsed.url, credential: credential)
            defaultLabel = parsed.displayHost
        }
        let failure = await performConnect(
            endpoint: endpoint, defaultLabel: defaultLabel, existingSavedID: nil,
            passwordToSave: passwordToSave)
        // A URI-carried secret does not stay on screen (or in a retry copy) once it worked.
        if failure == nil, passwordToSave != nil { connectionURI = "" }
    }

    /// A tap on a saved host: connect to it, preselecting its details in the form.
    func connectToSaved(_ id: UUID) async {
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

    /// Pairs a scanned/pasted link: connects the relay endpoint for `offer`, optionally
    /// with a password the user just typed. On success the host is saved (keyed on daemon
    /// identity), the password kept in the Keychain, and the pin recorded. On a password
    /// rejection nothing is saved and the session is torn down.
    func connectRelay(offer: ConnectionOffer, password: String?) async -> RelayConnectOutcome {
        let endpoint: DaemonEndpoint
        do {
            endpoint = try offer.makeEndpoint(secrets: relaySecrets, pins: pins, password: password)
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
            connection?.disconnect()
            connection = nil
            phase = .setup(.idle)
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
        relayOffer: ConnectionOffer? = nil, passwordToSave: String? = nil
    ) async -> ConnectionError? {
        phase = .setup(.connecting)
        directoryWatch?.cancel()
        connection?.disconnect()
        let connection = DaemonConnection(
            endpoint: endpoint, clientId: clientId, appVersion: Self.appVersion)
        self.connection = connection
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
                let change = pins.record(relayOffer)
                if case .daemonKeyChanged = change {
                    relaySecrets.savePassword("", serverID: relayOffer.serverID)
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
            currentHostID = savedID
            refreshHostContext()
            // First successful connection completes the first-run welcome.
            defaults.set(true, forKey: Keys.welcomeCompleted)
            let session = HostSession(client: connection)
            phase = .connected(session)
            watchAgentDirectory(session: session)
            await session.start()
            return nil
        } catch let error as ConnectionError {
            // S3: a saved relay host rejecting its stored password reroutes into the
            // password sheet (RootView reads relayPasswordRequest), not a dead-end failure.
            // Saved host only: the pairing path (existingSavedID == nil) gets its own
            // prompt from connectRelay's .passwordRequired, so re-review N5 doesn't double-fire.
            if let relayOffer, let savedID = existingSavedID,
                case .rejected(let reason) = error,
                reason == "password_required" || reason == "incorrect_password"
            {
                relayPasswordRequest = RelayPasswordRequest(offer: relayOffer, savedID: savedID)
                phase = .setup(.idle)
                return error
            }
            phase = .setup(.failed(Self.describe(error)))
            return error
        } catch {
            phase = .setup(.failed(error.localizedDescription))
            return .transport(error.localizedDescription)
        }
    }

    // MARK: Session lifecycle

    func disconnect() {
        directoryWatch?.cancel()
        closeAllSettingsSessions()
        connection?.disconnect()
        connection = nil
        currentHostID = nil
        phase = .setup(.idle)
        refreshHostContext()
    }

    /// "Add host…": close the current session and return to the connect screen, with the
    /// add-host methods sheet up (RootView).
    func addHost() {
        disconnect()
        addHostRequested = true
    }

    /// RootView shows the add-host methods sheet while true.
    var addHostRequested = false

    /// Switch host: close the current session cleanly, open the other. One live host at a time.
    func switchToHost(_ id: UUID) {
        guard id != currentHostID else { return }
        Task { await connectToSaved(id) }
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
        // A saved host can have more than one row for one daemon (two direct routes, two relay
        // routes). That row is the same daemon as the live session: reuse it rather than opening
        // a second socket with this client id.
        let liveServerID = currentHostID.flatMap { savedHosts.host($0)?.serverID }
        let sameDaemon = liveServerID != nil && savedHosts.host(id)?.serverID == liveServerID
        if id == currentHostID || sameDaemon {
            // The live host is never opened twice: reuse its session, or report unavailable
            // while the socket is down.
            if case .connected(let session) = phase { return session }
            return nil
        }
        if let cached = settingsSessions[id] {
            return cached.session
        }
        if let inFlight = settingsSessionTasks[id] {
            return await inFlight.task.value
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
            endpoint: endpoint, clientId: clientId, appVersion: Self.appVersion)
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
        if currentHostID == id { currentHostID = nil }
        refreshHostContext()
    }

    /// Danger zone (M16): forgets the saved endpoint + Keychain secret, then if it was the
    /// connected host, switches to another saved host or back to the connect screen.
    func removeHost(_ id: UUID) {
        let wasCurrent = currentHostID == id
        if let saved = savedHosts.host(id), let serverID = saved.serverID {
            pins.forget(serverID: serverID)
            relaySecrets.savePassword("", serverID: serverID)
        }
        forgetSavedHost(id)
        guard wasCurrent else { return }
        if let other = savedHosts.mostRecent {
            Task { await connectToSaved(other.id) }
        } else {
            disconnect()
        }
    }

    func renameSavedHost(_ id: UUID, label: String) {
        savedHosts.rename(id, label: label)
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
        // The live socket was on the route just removed. Reconnect through the one that
        // remains (upstream switches routes without dropping the host).
        if removedLiveRoute, currentHostID == hostID {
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
    }

    /// The host rows' status dot (SA48). One connection at a time: only the host this session
    /// is on has live state, and every other saved host is offline here. Called from a view body
    /// through `HostSwitchContext.hostStatus`, so the session read is observed and the dot
    /// follows a reconnect without rebuilding the saved-host snapshot.
    private func liveHostStatus(_ id: UUID) -> HostConnectionStatus {
        guard id == currentHostID, case .connected(let session) = phase else { return .offline }
        return HostConnectionStatus(session.connection)
    }

    private func refreshHostContext() {
        let entries = savedHosts.entries(current: currentHostID, activeRouteID: liveRouteID)
        hostContext.update(hosts: entries)
        savedHostsSnapshot = entries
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
        case .disconnected: "Disconnected."
        }
    }

    // MARK: Agent directory (Phase D G16)

    /// The last published projection: the write happens only when ids, titles or
    /// attention change — never per stream event, never per snapshot fetch.
    private var lastDirectoryProjection: [AgentDirectoryEntry] = []
    private var lastDirectoryAttention: [String] = []

    /// The latest simple permission request for an agent, plus the daemon server
    /// id to answer on. Backs the notification action provider (G19).
    func latestSimplePermissionRequest(for agentId: String) -> (AgentPermissionRequest, String)? {
        guard case .connected(let session) = phase,
            let serverID = currentHostID.flatMap({ savedHosts.host($0)?.serverID }),
            !serverID.isEmpty
        else { return nil }
        let store = session.conversation(for: agentId)
        guard let request = store.pendingPermissions.last(where: {
            PermissionNotificationMapping.actions(for: $0) != nil
        }) else { return nil }
        return (request, serverID)
    }

    /// Sends a notification Allow/Deny through the store's permission path (G19):
    /// verifies the request is still pending, sends, and waits up to ~8 s for the
    /// daemon's confirmation (the request leaving `pendingPermissions`) before
    /// reporting success. Records the line, which the transcript shows only
    /// after that confirmation (D8). Never switches the visible connection to
    /// another host: answering on a different daemon silently is out of scope,
    /// so a host mismatch is a failure and the coordinator posts "Open".
    func performPermissionAction(_ action: PendingPermissionAction) async -> Bool {
        guard case .connected(let session) = phase,
            let serverID = currentHostID.flatMap({ savedHosts.host($0)?.serverID }),
            serverID == action.hostServerID
        else { return false }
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
