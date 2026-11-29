import Foundation

// Orchestration skills. The daemon owns the installation: bundled skill folders are copied into
// the agent homes (`~/.agents`, `~/.claude`, `~/.codex`, `~/.gemini/config`), and the selection
// rides the daemon config. The settings row drives install, update, uninstall and the selection
// through the `agent.skills.*` RPC family, gated on `features.skillManagement`.
// Source: packages/protocol/src/agent-profile.ts `AgentSkillSelectionSchema`;
// packages/protocol/src/messages.ts `AgentSkillsStatusSchema` and the `agent.skills.*` schemas.

/// How the host selects which orchestration skills agents get.
public enum AgentSkillSelection: Sendable, Hashable, Codable {
    /// Every skill the host has installed.
    case all
    /// Only these skill ids.
    case custom([String])

    /// One line for settings, e.g. "All skills" or "Custom (2 selected)".
    public var label: String {
        switch self {
        case .all: "All skills"
        case .custom(let ids): ids.count == 1 ? "Custom (1 selected)" : "Custom (\(ids.count) selected)"
        }
    }

    private enum CodingKeys: String, CodingKey { case mode, skills }

    /// `AgentSkillSelectionSchema` is a `mode` discriminant. An unknown or missing mode reads as
    /// `all`, matching the daemon's own coercion (`selection-store.ts` `coerceSkillSelection`).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let mode = try c.decodeIfPresent(String.self, forKey: .mode), mode == "custom" else {
            self = .all
            return
        }
        self = .custom((try? c.decodeIfPresent([String].self, forKey: .skills)) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .all:
            try c.encode("all", forKey: .mode)
        case .custom(let ids):
            try c.encode("custom", forKey: .mode)
            try c.encode(ids, forKey: .skills)
        }
    }
}

extension DaemonConfig {
    /// Reads `skills.selection` from the raw config JSON. Returns `nil` when the host carries no
    /// selection (older daemons, or skills not configured).
    public var skillsSelection: AgentSkillSelection? {
        guard case .object(let root)? = skills else { return nil }
        guard case .object(let selection)? = root["selection"] else { return nil }
        switch selection["mode"]?.stringValue {
        case "all": return .all
        case "custom":
            guard case .array(let items)? = selection["skills"] else { return .custom([]) }
            return .custom(items.compactMap(\.stringValue))
        default: return nil
        }
    }
}

// MARK: - Status

/// One planned change between the bundled skills and what is on disk.
/// Source: `messages.ts` `AgentSkillOperationSchema`.
public struct AgentSkillOperation: Sendable, Hashable, Decodable {
    public enum Kind: Sendable, Hashable {
        case add
        case update
        case delete
        /// A kind this client does not know; never offered as a maintenance update.
        case unknown(String)
    }

    public var kind: Kind
    public var name: String

    private enum CodingKeys: String, CodingKey { case kind, name }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        let raw = try c.decode(String.self, forKey: .kind)
        switch raw {
        case "add": kind = .add
        case "update": kind = .update
        case "delete": kind = .delete
        default: kind = .unknown(raw)
        }
    }
}

/// Where the host's installed skills stand relative to the bundle it ships.
/// Source: `messages.ts` `AgentSkillsStatusSchema` `state`.
public enum AgentSkillsState: Sendable, Hashable {
    case notInstalled
    case upToDate
    case drift
    case unknown(String)
}

/// Everything the settings UI needs to render skills in one round trip.
/// Source: `messages.ts` `AgentSkillsStatusSchema`.
public struct AgentSkillsStatus: Sendable, Hashable, Decodable {
    public var state: AgentSkillsState
    /// Planned changes. `delete` entries appear when deselected skills are still on disk.
    public var ops: [AgentSkillOperation]
    /// Every skill the bundled host ships, sorted. The selectable catalog.
    public var available: [String]
    /// Managed skills with a directory in at least one agent home, sorted.
    public var installed: [String]
    public var selection: AgentSkillSelection

    private enum CodingKeys: String, CodingKey { case state, ops, available, installed, selection }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawState = (try? c.decodeIfPresent(String.self, forKey: .state)) ?? ""
        switch rawState {
        case "not-installed": state = .notInstalled
        case "up-to-date": state = .upToDate
        case "drift": state = .drift
        default: state = .unknown(rawState)
        }
        ops = (try? c.decodeIfPresent([AgentSkillOperation].self, forKey: .ops)) ?? []
        available = (try? c.decodeIfPresent([String].self, forKey: .available)) ?? []
        installed = (try? c.decodeIfPresent([String].self, forKey: .installed)) ?? []
        selection = (try? c.decodeIfPresent(AgentSkillSelection.self, forKey: .selection)) ?? .all
    }
}

/// The directories a save would delete that the request had not confirmed.
/// Source: `messages.ts` `AgentSkillsConfirmationSchema`.
public struct AgentSkillsConfirmation: Sendable, Hashable, Decodable {
    public var removals: [String]

    private enum CodingKeys: String, CodingKey { case removals }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        removals = (try? c.decodeIfPresent([String].self, forKey: .removals)) ?? []
    }
}

/// A save's answer: the resulting status plus, when the save did nothing, the deletions it needs
/// confirmed. Retry with those names to apply it.
/// Source: `messages.ts` `AgentSkillsSaveResultSchema`.
public struct AgentSkillsSaveResult: Sendable, Hashable, Decodable {
    public var status: AgentSkillsStatus
    public var confirmationRequired: AgentSkillsConfirmation?

    private enum CodingKeys: String, CodingKey { case confirmationRequired }

    public init(from decoder: Decoder) throws {
        status = try AgentSkillsStatus(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        confirmationRequired = try c.decodeIfPresent(
            AgentSkillsConfirmation.self, forKey: .confirmationRequired)
    }
}

// MARK: - RPCs

/// `agent.skills.get_status.request` (permission `daemon.read`).
public struct AgentSkillsGetStatusRequest: PaseoRequest {
    public static let type = "agent.skills.get_status.request"
    public static let responseType = "agent.skills.get_status.response"
    public var requestId = ""
    public init() {}
    public typealias Response = AgentSkillsStatusResponse
}

/// `agent.skills.reconcile.request` (permission `daemon.write`): installs missing skills and
/// updates changed ones. Never deletes.
public struct AgentSkillsReconcileRequest: PaseoRequest {
    public static let type = "agent.skills.reconcile.request"
    public static let responseType = "agent.skills.reconcile.response"
    public var requestId = ""
    public init() {}
    public typealias Response = AgentSkillsStatusResponse
}

/// `agent.skills.uninstall.request` (permission `daemon.write`): removes every Paseo-managed
/// skill directory from the agent homes.
public struct AgentSkillsUninstallRequest: PaseoRequest {
    public static let type = "agent.skills.uninstall.request"
    public static let responseType = "agent.skills.uninstall.response"
    public var requestId = ""
    public init() {}
    public typealias Response = AgentSkillsStatusResponse
}

/// `agent.skills.save_selection.request` (permission `daemon.write`): saves the selection and
/// converges the directories. `confirmedRemovals` names deletions the user approved.
public struct AgentSkillsSaveSelectionRequest: PaseoRequest {
    public static let type = "agent.skills.save_selection.request"
    public static let responseType = "agent.skills.save_selection.response"
    public var requestId = ""
    public var selection: AgentSkillSelection
    public var confirmedRemovals: [String]?

    public init(selection: AgentSkillSelection, confirmedRemovals: [String]? = nil) {
        self.selection = selection
        self.confirmedRemovals = confirmedRemovals
    }
    public typealias Response = AgentSkillsSaveResult
}

/// The payload of the three status RPCs: the status fields plus `requestId`.
public struct AgentSkillsStatusResponse: Decodable, Sendable {
    public var requestId: String
    public var status: AgentSkillsStatus

    private enum CodingKeys: String, CodingKey { case requestId }

    public init(from decoder: Decoder) throws {
        status = try AgentSkillsStatus(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestId = (try? c.decodeIfPresent(String.self, forKey: .requestId)) ?? ""
    }
}
