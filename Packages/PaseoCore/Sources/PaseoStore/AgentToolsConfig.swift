import Foundation
import PaseoProtocol

// One "Enable tools" setting with tool groups (upstream 95cc11ab7b).
// Source: `packages/app/src/screens/settings/agent-tools-config.ts`, `tool-groups.ts`.
// Hosts without `features.daemonToolsConfig` keep the legacy switches: the master writes
// `mcp.injectIntoAgents`, and only the browser group is controllable (`browserTools.enabled`).

/// One of the daemon's built-in tool groups. Raw values are the wire names.
public enum AgentToolGroup: String, Sendable, Hashable, CaseIterable {
    case orchestration
    case schedules
    case changeRequests
    case browser
}

/// The four group switches as the host holds them.
public struct AgentToolGroups: Sendable, Hashable {
    public var orchestration: Bool
    public var schedules: Bool
    public var changeRequests: Bool
    public var browser: Bool

    public init(
        orchestration: Bool = true, schedules: Bool = true,
        changeRequests: Bool = true, browser: Bool = false
    ) {
        self.orchestration = orchestration
        self.schedules = schedules
        self.changeRequests = changeRequests
        self.browser = browser
    }

    public subscript(group: AgentToolGroup) -> Bool {
        get {
            switch group {
            case .orchestration: orchestration
            case .schedules: schedules
            case .changeRequests: changeRequests
            case .browser: browser
            }
        }
        set {
            switch group {
            case .orchestration: orchestration = newValue
            case .schedules: schedules = newValue
            case .changeRequests: changeRequests = newValue
            case .browser: browser = newValue
            }
        }
    }
}

/// What the Agents settings page draws: the master switch, the group switches, and whether the
/// host can control groups individually.
public struct AgentToolsState: Sendable, Hashable {
    public var enabled: Bool
    public var groups: AgentToolGroups
    public var supportsGroupControls: Bool
}

/// The pure logic behind the Agents page's tools section, ported from `agent-tools-config.ts`.
public enum AgentToolsConfig {
    /// Tools are on by default. A host whose legacy injection flag is explicitly false keeps
    /// them off (upstream `isHostAgentToolsEnabled`).
    public static func isEnabled(_ config: DaemonConfig?) -> Bool {
        guard let config else { return true }
        return config.tools?.enabled ?? (config.mcp?.injectIntoAgents != false)
    }

    public static func resolve(
        config: DaemonConfig?, supportsToolsConfig: Bool
    ) -> AgentToolsState {
        let enabled = isEnabled(config)
        let groups = AgentToolGroups(
            orchestration: config?.tools?.groups?.orchestration ?? true,
            schedules: config?.tools?.groups?.schedules ?? true,
            changeRequests: config?.tools?.groups?.changeRequests ?? true,
            // COMPAT(daemonToolsConfig): without `tools.groups.browser` the legacy switch is the
            // fallback; a host that never set it has browser tools off.
            browser: config?.tools?.groups?.browser
                ?? (config?.browserTools?.enabled == true))
        return AgentToolsState(
            enabled: enabled, groups: groups, supportsGroupControls: supportsToolsConfig)
    }

    /// The master switch's patch. A new host writes `tools.enabled`; an old one keeps writing
    /// `mcp.injectIntoAgents`.
    public static func masterPatch(
        enabled: Bool, supportsToolsConfig: Bool
    ) -> DaemonConfigPatch {
        var patch = DaemonConfigPatch()
        if supportsToolsConfig {
            patch.tools = .init(enabled: enabled)
        } else {
            patch.mcp = .init(injectIntoAgents: enabled)
        }
        return patch
    }

    /// One group's patch, or nil when an old host cannot control that group. Only the browser
    /// group maps to a legacy switch.
    public static func groupPatch(
        _ group: AgentToolGroup, enabled: Bool, supportsToolsConfig: Bool
    ) -> DaemonConfigPatch? {
        var patch = DaemonConfigPatch()
        if supportsToolsConfig {
            var groups = DaemonConfigPatch.Tools.Groups()
            switch group {
            case .orchestration: groups.orchestration = enabled
            case .schedules: groups.schedules = enabled
            case .changeRequests: groups.changeRequests = enabled
            case .browser: groups.browser = enabled
            }
            patch.tools = .init(groups: groups)
            return patch
        }
        // COMPAT(daemonToolsConfig): the legacy config only exposes browser tools.
        guard group == .browser else { return nil }
        patch.browserTools = .init(enabled: enabled)
        return patch
    }
}
