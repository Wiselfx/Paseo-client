// A daemon tool group behind the Agents page's one "Enable tools" switch (upstream 95cc11ab7b).

/// One of the daemon's built-in tool groups. Raw values are the wire names.
public enum AgentToolGroup: String, Sendable, Hashable, CaseIterable {
    case orchestration
    case schedules
    case changeRequests
    case browser
}
