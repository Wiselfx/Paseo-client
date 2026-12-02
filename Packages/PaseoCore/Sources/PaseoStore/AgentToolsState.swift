// What the Agents settings page's tools section draws (upstream 95cc11ab7b).

/// What the Agents settings page draws: the master switch, the group switches, and whether the
/// host can control groups individually.
public struct AgentToolsState: Sendable, Hashable {
    public var enabled: Bool
    public var groups: AgentToolGroups
    public var supportsGroupControls: Bool
}
