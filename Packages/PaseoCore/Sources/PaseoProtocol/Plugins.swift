import Foundation

// Plugin management: the installed-plugin list, install / update / uninstall, and the source
// reference grammar. Source: packages/protocol/src/messages.ts (`plugin.*` requests and
// responses, `PluginListItemSchema`, `PluginInstallationSchema`, `PluginUpdate*Schema`),
// packages/protocol/src/plugin-source-reference.ts and packages/protocol/src/plugin-registry.ts.
//
// Capability gates (server_info.features): `pluginManagement` for the list and directory
// installs, `pluginSourceInstallation` for a source install, `pluginSourceUpdates` for the
// reviewed update preview/apply. A daemon without one answers `unknown_schema`; the store
// refuses the call client-side instead of surfacing that.
//
// Every list row's enum fields decode leniently. The daemon's schema is closed, but an app older
// than its host must keep the rows it understands, so an unknown status becomes `.unknown`
// rather than failing the whole response.

// MARK: - Installed plugins

/// `PluginStatusSchema`.
public enum PluginStatus: String, Sendable, Hashable, Decodable {
    case running
    case disabled
    case failed
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PluginStatus(rawValue: raw) ?? .unknown
    }
}

/// `PluginNpmInstallationSchema`: the npm artifact an install resolved.
public struct PluginNpmInstallation: Sendable, Hashable, Decodable {
    public var packageName: String
    public var requestedSpec: String
    public var version: String
    public var integrity: String

    private enum K: String, CodingKey { case packageName, requestedSpec, version, integrity }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        packageName = try c.decodeIfPresent(String.self, forKey: .packageName) ?? ""
        requestedSpec = try c.decodeIfPresent(String.self, forKey: .requestedSpec) ?? ""
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        integrity = try c.decodeIfPresent(String.self, forKey: .integrity) ?? ""
    }
}

/// `PluginRegistryIdentitySchema`: the registry a plugin came from, and its ID there.
public struct PluginRegistryIdentity: Sendable, Hashable, Codable {
    public var url: String
    public var id: String

    public init(url: String, id: String) {
        self.url = url
        self.id = id
    }
}

/// `PluginSourceIdentitySchema`: where an installation's code comes from. A registry install
/// keeps the registry identity so the directory can show it as installed.
public enum PluginSourceIdentity: Sendable, Hashable {
    case directory(path: String)
    case git(remote: String, pluginPath: String, registry: PluginRegistryIdentity?)
    case npm(packageName: String, pluginPath: String, registry: PluginRegistryIdentity?)

    public var kind: String {
        switch self {
        case .directory: "directory"
        case .git: "git"
        case .npm: "npm"
        }
    }

    public var pluginPath: String? {
        switch self {
        case .directory: nil
        case .git(_, let path, _): path
        case .npm(_, let path, _): path
        }
    }
}

extension PluginSourceIdentity: Codable {
    private enum K: String, CodingKey { case kind, path, remote, pluginPath, packageName, registry }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "directory":
            self = .directory(path: try c.decode(String.self, forKey: .path))
        case "git":
            self = .git(
                remote: try c.decode(String.self, forKey: .remote),
                pluginPath: try c.decode(String.self, forKey: .pluginPath),
                registry: try c.decodeIfPresent(PluginRegistryIdentity.self, forKey: .registry))
        case "npm":
            self = .npm(
                packageName: try c.decode(String.self, forKey: .packageName),
                pluginPath: try c.decode(String.self, forKey: .pluginPath),
                registry: try c.decodeIfPresent(PluginRegistryIdentity.self, forKey: .registry))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: c, debugDescription: "Unknown plugin source identity")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(kind, forKey: .kind)
        switch self {
        case .directory(let path):
            try c.encode(path, forKey: .path)
        case .git(let remote, let pluginPath, let registry):
            try c.encode(remote, forKey: .remote)
            try c.encode(pluginPath, forKey: .pluginPath)
            try c.encodeIfPresent(registry, forKey: .registry)
        case .npm(let packageName, let pluginPath, let registry):
            try c.encode(packageName, forKey: .packageName)
            try c.encode(pluginPath, forKey: .pluginPath)
            try c.encodeIfPresent(registry, forKey: .registry)
        }
    }
}

/// `PluginInstallationSchema`: the source an installed plugin came from, and its revision.
public struct PluginInstallation: Sendable, Hashable, Decodable {
    public var identity: PluginSourceIdentity
    public var currentRevision: String?

    public init(identity: PluginSourceIdentity, currentRevision: String? = nil) {
        self.identity = identity
        self.currentRevision = currentRevision
    }

    private enum K: String, CodingKey { case identity, currentRevision }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        identity = try c.decode(PluginSourceIdentity.self, forKey: .identity)
        currentRevision = try c.decodeIfPresent(String.self, forKey: .currentRevision)
    }
}

/// `PluginListItemSchema`: one configured (installed or built-in) plugin.
public struct PluginListItem: Sendable, Hashable, Decodable, Identifiable {
    public var id: String
    public var name: String?
    public var icon: String?
    public var media: [String]?
    public var description: String?
    public var path: String
    public var enabled: Bool
    public var status: PluginStatus
    /// "directory" or "git"; npm installs leave it out and carry `npm` instead.
    public var source: String?
    public var npm: PluginNpmInstallation?
    public var installation: PluginInstallation?
    public var remote: String?
    public var ref: String?
    public var commit: String?
    public var error: String?

    private enum K: String, CodingKey {
        case id, name, icon, media, description, path, enabled, status, source, npm
        case installation, remote, ref, commit, error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        media = try c.decodeIfPresent([String].self, forKey: .media)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        status = (try? c.decode(PluginStatus.self, forKey: .status)) ?? .unknown
        source = try c.decodeIfPresent(String.self, forKey: .source)
        npm = try c.decodeIfPresent(PluginNpmInstallation.self, forKey: .npm)
        installation = try c.decodeIfPresent(PluginInstallation.self, forKey: .installation)
        remote = try c.decodeIfPresent(String.self, forKey: .remote)
        ref = try c.decodeIfPresent(String.self, forKey: .ref)
        commit = try c.decodeIfPresent(String.self, forKey: .commit)
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

extension PluginListItem {
    /// The manifest's display name, or the ID when it has none (`pluginDisplayName`).
    public var displayName: String { name ?? id }

    /// The registry listing this plugin installed, when it came from a registry
    /// (`installedListingId`).
    public var installedListingID: String? {
        guard let identity = installation?.identity else { return nil }
        switch identity {
        case .directory: return nil
        case .git(_, _, let registry), .npm(_, _, let registry): return registry?.id
        }
    }
}

extension Array where Element == PluginListItem {
    /// Installed plugins by the registry listing they came from (`installedByListing`).
    public func installedByListing() -> [String: PluginListItem] {
        var result: [String: PluginListItem] = [:]
        for plugin in self {
            if let id = plugin.installedListingID { result[id] = plugin }
        }
        return result
    }
}

// MARK: - Updates

/// `PluginUpdateTargetSchema`: the reviewed artifact an update installs.
public enum PluginUpdateTarget: Sendable, Hashable, Codable {
    case git(commit: String)
    case npm(version: String, resolved: String, integrity: String)

    public var kind: String {
        switch self {
        case .git: "git"
        case .npm: "npm"
        }
    }

    private enum K: String, CodingKey { case kind, commit, version, resolved, integrity }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "git":
            self = .git(commit: try c.decode(String.self, forKey: .commit))
        case "npm":
            self = .npm(
                version: try c.decode(String.self, forKey: .version),
                resolved: try c.decode(String.self, forKey: .resolved),
                integrity: try c.decode(String.self, forKey: .integrity))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: c, debugDescription: "Unknown plugin update target")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(kind, forKey: .kind)
        switch self {
        case .git(let commit):
            try c.encode(commit, forKey: .commit)
        case .npm(let version, let resolved, let integrity):
            try c.encode(version, forKey: .version)
            try c.encode(resolved, forKey: .resolved)
            try c.encode(integrity, forKey: .integrity)
        }
    }
}

/// `PluginUpdateSelectionSchema`: what the client asks the host to check.
public enum PluginUpdateSelection: Sendable, Hashable, Encodable {
    case git(ref: String)
    case npm(version: String)

    private enum K: String, CodingKey { case kind, ref, version }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case .git(let ref):
            try c.encode("git", forKey: .kind)
            try c.encode(ref, forKey: .ref)
        case .npm(let version):
            try c.encode("npm", forKey: .kind)
            try c.encode(version, forKey: .version)
        }
    }
}

/// `PluginUpdateProposalSchema`: a reviewed update the client may apply. The expected fields name
/// the installation the proposal was reviewed against, so a plugin that changed since then fails
/// instead of updating something else.
public struct PluginUpdateProposal: Sendable, Hashable, Codable, Identifiable {
    public struct Expected: Sendable, Hashable, Codable {
        public var identity: PluginSourceIdentity
        public var installationRoot: String
        public var revision: String
    }

    public var id: String
    public var expected: Expected
    public var target: PluginUpdateTarget
}

/// `PluginUpdatePreviewSchema.outcome`. "installed-newer" and "local" mean no update is offered.
public enum PluginUpdateOutcome: String, Sendable, Hashable, Decodable {
    case update
    case current
    case installedNewer = "installed-newer"
    case local
    case error
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PluginUpdateOutcome(rawValue: raw) ?? .unknown
    }
}

/// `PluginUpdatePreviewSchema`: one plugin's update review.
public struct PluginUpdatePreview: Sendable, Hashable, Decodable, Identifiable {
    public var id: String
    public var outcome: PluginUpdateOutcome
    public var current: PluginInstallation?
    public var target: PluginUpdateTarget?
    public var links: [String]
    public var proposal: PluginUpdateProposal?
    public var error: String?

    private enum K: String, CodingKey { case id, outcome, current, target, links, proposal, error }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        outcome = (try? c.decode(PluginUpdateOutcome.self, forKey: .outcome)) ?? .unknown
        current = try c.decodeIfPresent(PluginInstallation.self, forKey: .current)
        target = try c.decodeIfPresent(PluginUpdateTarget.self, forKey: .target)
        links = try c.decodeIfPresent([String].self, forKey: .links) ?? []
        proposal = try c.decodeIfPresent(PluginUpdateProposal.self, forKey: .proposal)
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

/// `PluginUpdateResultSchema.outcome`.
public enum PluginUpdateResultOutcome: String, Sendable, Hashable, Decodable {
    case updated
    case error
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PluginUpdateResultOutcome(rawValue: raw) ?? .unknown
    }
}

/// `PluginUpdateResultSchema`: what `plugin.source.update.apply` did for one proposal.
public struct PluginUpdateResult: Sendable, Hashable, Decodable, Identifiable {
    public var id: String
    public var outcome: PluginUpdateResultOutcome
    public var plugin: PluginListItem?
    public var error: String?
    public var warning: String?
}

/// `PluginSourceStatusItemSchema`: the source and revision of an installed managed plugin.
public struct PluginSourceStatusItem: Sendable, Hashable, Decodable, Identifiable {
    public var id: String
    /// "directory" or "git".
    public var source: String
    public var npm: PluginNpmInstallation?
    public var installation: PluginInstallation?
    public var path: String
    public var remote: String?
    public var ref: String?
    public var currentCommit: String?
    public var latestCommit: String?
    public var commitsBehind: Int?
    public var updateAvailable: Bool?
}

/// `PluginSourceUpdateItemSchema`: the result of `plugin.source.update` (the legacy bulk update).
public struct PluginSourceUpdateItem: Sendable, Hashable, Decodable, Identifiable {
    public var id: String
    public var previousCommit: String
    public var currentCommit: String
    public var commits: Int
    public var updated: Bool
}

// MARK: - Status events

// Source: messages.ts `PluginCatalogChangedStatusPayloadSchema` (:4428-4431)

/// `status` with `payload.status == "plugin_catalog_changed"`, emitted once per plugin whenever
/// the daemon starts, stops, installs, removes or fails one — including changes another client or
/// the CLI made. The plugin list refetches so every row shows the daemon's answer.
public struct PluginCatalogChanged: Decodable, Sendable {
    public var status: String
    public var pluginId: String
}

// MARK: - Requests

/// `plugin.list.request` — the host's configured plugins.
public struct PluginListRequest: PaseoRequest {
    public static let type = "plugin.list.request"
    public static let responseType = "plugin.list.response"
    public var requestId = ""
    public init() {}

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugins: [PluginListItem]

        private enum K: String, CodingKey { case requestId, plugins }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
            plugins = try c.decodeIfPresent([PluginListItem].self, forKey: .plugins) ?? []
        }
    }
}

// MARK: - Logs

/// One line of a plugin subprocess's captured output (`PluginLogEntrySchema`). The daemon keeps a
/// bounded tail — at most 500 entries and 256 KiB, with each line capped at 16 KiB — oldest first.
/// `sequence` starts at 1 and keeps counting after the oldest lines are dropped, so it identifies a
/// line even when the retained tail no longer starts at 1.
public struct PluginLogEntry: Sendable, Hashable, Decodable, Identifiable {
    public var sequence: Int
    /// ISO 8601 with milliseconds, as the daemon stamped it. Kept as text so the app shows the
    /// host's exact time without re-formatting it.
    public var timestamp: String
    public var stream: PluginLogStream
    public var message: String

    public var id: Int { sequence }

    private enum K: String, CodingKey { case sequence, timestamp, stream, message }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        sequence = try c.decodeIfPresent(Int.self, forKey: .sequence) ?? 0
        timestamp = try c.decodeIfPresent(String.self, forKey: .timestamp) ?? ""
        stream = (try? c.decode(PluginLogStream.self, forKey: .stream)) ?? .unknown
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
    }
}

/// `PluginLogEntrySchema.stream`: stdout and stderr are captured separately so a failure is not
/// lost among normal output. An unknown stream keeps the line rather than failing the whole tail.
public enum PluginLogStream: String, Sendable, Hashable, Decodable {
    case stdout
    case stderr
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PluginLogStream(rawValue: raw) ?? .unknown
    }
}

/// `plugin.logs.get.request` — the bounded stdout/stderr tail captured for one plugin. Gated by
/// `features.pluginLogs` (added in v0.4.0); a host without it answers `unknown_schema`.
public struct PluginLogsGetRequest: PaseoRequest {
    public static let type = "plugin.logs.get.request"
    public static let responseType = "plugin.logs.get.response"
    public var requestId = ""
    public var pluginId: String

    public init(pluginId: String) {
        self.pluginId = pluginId
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var pluginId: String
        public var entries: [PluginLogEntry]

        private enum K: String, CodingKey { case requestId, pluginId, entries }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
            pluginId = try c.decodeIfPresent(String.self, forKey: .pluginId) ?? ""
            entries = try c.decodeIfPresent([PluginLogEntry].self, forKey: .entries) ?? []
        }
    }
}

/// `plugin.source.install.request` — install from a registry ID or any source the CLI accepts.
/// Gated by `features.pluginSourceInstallation`; the daemon may take minutes (it fetches and
/// builds), so the caller should use a long timeout.
public struct PluginSourceInstallRequest: PaseoRequest {
    public static let type = "plugin.source.install.request"
    public static let responseType = "plugin.source.install.response"
    public var requestId = ""
    public var source: String
    public var id: String?
    public var ref: String?
    /// COMPAT(plugin-source-path): accepted for v0.7 clients; the current app folds the path
    /// into `source` instead. Kept so an older host still understands the frame.
    public var pluginPath: String?

    public init(source: String, id: String? = nil, ref: String? = nil, pluginPath: String? = nil) {
        self.source = source
        self.id = id
        self.ref = ref
        self.pluginPath = pluginPath
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugin: PluginListItem
    }
}

/// `plugin.directory.install.request` — install a plugin from a local folder.
public struct PluginDirectoryInstallRequest: PaseoRequest {
    public static let type = "plugin.directory.install.request"
    public static let responseType = "plugin.directory.install.response"
    public var requestId = ""
    public var path: String
    public var id: String?

    public init(path: String, id: String? = nil) {
        self.path = path
        self.id = id
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugin: PluginListItem
    }
}

/// `plugin.directory.inspect.request` — read a local folder's plugin ID before installing.
public struct PluginDirectoryInspectRequest: PaseoRequest {
    public static let type = "plugin.directory.inspect.request"
    public static let responseType = "plugin.directory.inspect.response"
    public var requestId = ""
    public var path: String

    public init(path: String) {
        self.path = path
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var id: String
    }
}

/// `plugin.source.update.preview.request` — check installed plugins for a reviewed update.
public struct PluginSourceUpdatePreviewRequest: PaseoRequest {
    public static let type = "plugin.source.update.preview.request"
    public static let responseType = "plugin.source.update.preview.response"
    public var requestId = ""
    public var pluginId: String?
    public var target: PluginUpdateSelection?

    public init(pluginId: String? = nil, target: PluginUpdateSelection? = nil) {
        self.pluginId = pluginId
        self.target = target
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugins: [PluginUpdatePreview]

        private enum K: String, CodingKey { case requestId, plugins }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
            plugins = try c.decodeIfPresent([PluginUpdatePreview].self, forKey: .plugins) ?? []
        }
    }
}

/// `plugin.source.update.apply.request` — apply the proposals the user reviewed.
public struct PluginSourceUpdateApplyRequest: PaseoRequest {
    public static let type = "plugin.source.update.apply.request"
    public static let responseType = "plugin.source.update.apply.response"
    public var requestId = ""
    public var proposals: [PluginUpdateProposal]

    public init(proposals: [PluginUpdateProposal]) {
        self.proposals = proposals
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugins: [PluginUpdateResult]

        private enum K: String, CodingKey { case requestId, plugins }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
            plugins = try c.decodeIfPresent([PluginUpdateResult].self, forKey: .plugins) ?? []
        }
    }
}

/// `plugin.source.status.request` — the source and revision of installed managed plugins.
public struct PluginSourceStatusRequest: PaseoRequest {
    public static let type = "plugin.source.status.request"
    public static let responseType = "plugin.source.status.response"
    public var requestId = ""
    public var pluginId: String?

    public init(pluginId: String? = nil) {
        self.pluginId = pluginId
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugins: [PluginSourceStatusItem]

        private enum K: String, CodingKey { case requestId, plugins }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
            plugins = try c.decodeIfPresent([PluginSourceStatusItem].self, forKey: .plugins) ?? []
        }
    }
}

/// `plugin.source.update.request` — the legacy bulk update with no review step.
public struct PluginSourceUpdateRequest: PaseoRequest {
    public static let type = "plugin.source.update.request"
    public static let responseType = "plugin.source.update.response"
    public var requestId = ""
    public var pluginId: String?

    public init(pluginId: String? = nil) {
        self.pluginId = pluginId
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugins: [PluginSourceUpdateItem]

        private enum K: String, CodingKey { case requestId, plugins }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
            plugins = try c.decodeIfPresent([PluginSourceUpdateItem].self, forKey: .plugins) ?? []
        }
    }
}

/// `plugin.remove.request` — uninstall, deleting a managed source's download. The response
/// carries only the request ID; the removed row is gone from the next list.
public struct PluginRemoveRequest: PaseoRequest {
    public static let type = "plugin.remove.request"
    public static let responseType = "plugin.remove.response"
    public var requestId = ""
    public var pluginId: String

    public init(pluginId: String) {
        self.pluginId = pluginId
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String

        private enum K: String, CodingKey { case requestId }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
        }
    }
}

/// `plugin.enable.request`, `plugin.disable.request` and `plugin.reload.request`. Each answers
/// the plugin row as the host now sees it.
public struct PluginEnableRequest: PaseoRequest {
    public static let type = "plugin.enable.request"
    public static let responseType = "plugin.enable.response"
    public var requestId = ""
    public var pluginId: String
    public init(pluginId: String) { self.pluginId = pluginId }
    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugin: PluginListItem
    }
}

public struct PluginDisableRequest: PaseoRequest {
    public static let type = "plugin.disable.request"
    public static let responseType = "plugin.disable.response"
    public var requestId = ""
    public var pluginId: String
    public init(pluginId: String) { self.pluginId = pluginId }
    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugin: PluginListItem
    }
}

public struct PluginReloadRequest: PaseoRequest {
    public static let type = "plugin.reload.request"
    public static let responseType = "plugin.reload.response"
    public var requestId = ""
    public var pluginId: String
    public init(pluginId: String) { self.pluginId = pluginId }
    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var plugin: PluginListItem
    }
}

// MARK: - Source references

/// The install target a typed source reference names. `directory` installs a local folder;
/// `managed` installs from a registry ID, npm, GitHub or Git.
public struct PluginSourceReference: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case directory
        case managed
    }

    public var kind: Kind
    public var source: String
    public var pluginPath: String?

    public init(kind: Kind, source: String, pluginPath: String?) {
        self.kind = kind
        self.source = source
        self.pluginPath = pluginPath
    }
}

/// The source-reference grammar: which install target a typed string names, and how an
/// installation or identity reads back. Source: `plugin-source-reference.ts` and
/// `plugin-registry.ts`, verified against `plugin-source-reference.test.ts`.
public enum PluginSources {
    public static let defaultRegistryURL = "https://plugins.paseo.sh"

    /// `parsePluginSourceReference`. Order matters: an explicit prefix is stripped, then the
    /// path is split off, then a bare registry ID wins over interpreting the string as a
    /// source with a plugin path (a registry `owner/plugin` is not `owner` + `plugin`).
    public static func parseReference(_ reference: String) -> PluginSourceReference {
        let prefix = sourcePrefix(reference)
        let source = prefix.map { String(reference.dropFirst($0.count)) } ?? reference
        let parsed = splitPluginPath(source, scp: prefix != "npm:")
        if prefix == nil, isExplicitDirectoryShape(parsed.source) {
            return PluginSourceReference(
                kind: .directory, source: parsed.source, pluginPath: parsed.pluginPath)
        }
        if parseRegistryReference(reference) != nil {
            return PluginSourceReference(kind: .managed, source: reference, pluginPath: nil)
        }
        return PluginSourceReference(
            kind: .managed, source: (prefix ?? "") + parsed.source, pluginPath: parsed.pluginPath)
    }

    /// `parsePluginRegistryReference`: a bare `owner/plugin` or `host/owner/plugin`, or nil when
    /// the string is an explicit source (npm:, github:, a URL, a local path).
    public static func parseRegistryReference(
        _ source: String, defaultURL: String = defaultRegistryURL
    ) -> PluginRegistryIdentity? {
        let segments = source.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if segments.count == 2, isValidRegistryID(source) {
            let base = defaultURL.replacingOccurrences(
                of: "/+$", with: "", options: .regularExpression)
            return PluginRegistryIdentity(url: base, id: source)
        }
        let host = segments.first ?? ""
        if segments.count != 3 || host.isEmpty
            || host.range(of: "[.:]", options: .regularExpression) == nil
            || host.range(of: "[@?#\\\\]", options: .regularExpression) != nil
        {
            return nil
        }
        let id = segments[1...].joined(separator: "/")
        guard isValidRegistryID(id), let url = URL(string: "https://\(host)"),
            let origin = origin(of: url)
        else { return nil }
        return PluginRegistryIdentity(url: origin, id: id)
    }

    /// `formatPluginIdentity`: a directory path, a registry host/ID, or the npm/Git source.
    public static func formatIdentity(_ identity: PluginSourceIdentity) -> String {
        switch identity {
        case .directory(let path):
            return path
        case .git(let remote, let pluginPath, let registry):
            if let registry { return registryLabel(registry) }
            return joinedSource("git:\(remote)", pluginPath)
        case .npm(let packageName, let pluginPath, let registry):
            if let registry { return registryLabel(registry) }
            return joinedSource("npm:\(packageName)", pluginPath)
        }
    }

    /// `formatPluginInstallation`: the identity plus the revision, with a Git commit shortened.
    public static func formatInstallation(_ installation: PluginInstallation) -> String {
        let identity = formatIdentity(installation.identity)
        guard let revision = installation.currentRevision, !revision.isEmpty else {
            return identity
        }
        let shown: String
        if case .git = installation.identity {
            shown = String(revision.prefix(12))
        } else {
            shown = revision
        }
        return "\(identity) · \(shown)"
    }

    // MARK: Helpers

    static func isValidRegistryID(_ id: String) -> Bool {
        id.range(
            of: "^[a-z0-9]+(?:-[a-z0-9]+)*/[a-z0-9]+(?:-[a-z0-9]+)*$",
            options: .regularExpression) != nil
    }

    private static func registryLabel(_ registry: PluginRegistryIdentity) -> String {
        let host = URL(string: registry.url)?.host ?? registry.url
        return "\(host)/\(registry.id)"
    }

    private static func joinedSource(_ source: String, _ pluginPath: String) -> String {
        pluginPath == "." ? source : "\(source):\(pluginPath)"
    }

    private static func sourcePrefix(_ reference: String) -> String? {
        if reference.hasPrefix("npm:") { return "npm:" }
        if reference.hasPrefix("github:") { return "github:" }
        if reference.hasPrefix("git:"), !reference.hasPrefix("git://") { return "git:" }
        return nil
    }

    private static func splitPluginPath(
        _ reference: String, scp: Bool
    ) -> (source: String, pluginPath: String?) {
        guard let separator = reference.lastIndex(of: ":") else {
            return (reference, nil)
        }
        let pluginPath = String(reference[reference.index(after: separator)...])
        guard isPortableRelativePluginPath(pluginPath) else {
            return (reference, nil)
        }
        if let scheme = reference.range(of: "://") {
            let afterScheme = reference.index(scheme.lowerBound, offsetBy: 3)
            guard let pathStart = reference[afterScheme...].firstIndex(of: "/") else {
                return (reference, nil)
            }
            if separator < pathStart { return (reference, nil) }
        } else if scp, let scpSeparator = scpSeparatorIndex(reference),
            separator == scpSeparator
        {
            return (reference, nil)
        }
        return (String(reference[..<separator]), pluginPath)
    }

    /// The index of the colon in a scp-style `user@host:` prefix, or nil.
    private static func scpSeparatorIndex(_ reference: String) -> String.Index? {
        var index = reference.startIndex
        while index < reference.endIndex, reference[index] != "/", reference[index] != "@",
            !reference[index].isWhitespace
        {
            index = reference.index(after: index)
        }
        guard index < reference.endIndex, reference[index] == "@" else { return nil }
        index = reference.index(after: index)
        let hostStart = index
        while index < reference.endIndex, reference[index] != ":",
            !reference[index].isWhitespace
        {
            index = reference.index(after: index)
        }
        guard index < reference.endIndex, reference[index] == ":", index > hostStart else {
            return nil
        }
        return index
    }

    private static func isPortableRelativePluginPath(_ path: String) -> Bool {
        if path == "." { return true }
        if path.isEmpty { return false }
        if path.hasPrefix("/") || path.hasPrefix("\\") { return false }
        if path.range(of: "^[A-Za-z]:", options: .regularExpression) != nil { return false }
        if path.contains(":") { return false }
        let parts = path.split(
            omittingEmptySubsequences: false,
            whereSeparator: { $0 == "/" || $0 == "\\" })
        return parts.allSatisfy { part in
            let value = String(part)
            return !value.isEmpty && value != "." && value != ".."
        }
    }

    private static func isExplicitDirectoryShape(_ source: String) -> Bool {
        if source == "." || source == ".." { return true }
        if source.hasPrefix("./") || source.hasPrefix(".\\") { return true }
        if source.hasPrefix("../") || source.hasPrefix("..\\") { return true }
        if source.hasPrefix("/") { return true }
        if source.hasPrefix("~") { return true }
        if source.hasPrefix("\\\\") { return true }
        let characters = Array(source.prefix(3))
        if characters.count == 3, characters[0].isLetter, characters[1] == ":",
            characters[2] == "/" || characters[2] == "\\"
        {
            return true
        }
        return false
    }

    private static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme, let host = url.host else { return nil }
        // JS `URL.origin` omits the scheme's default port; match it so a host written as
        // `registry.example:443/owner/plugin` reads back as `https://registry.example`.
        if let port = url.port,
            !((scheme == "https" && port == 443) || (scheme == "http" && port == 80))
        {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }
}
