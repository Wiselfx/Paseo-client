#if canImport(UIKit)
import PaseoStore

/// The group rows' copy, from upstream `settings.host.tools.groups` (en.ts, 95cc11ab7b).
extension AgentToolGroup {
    var title: String {
        switch self {
        case .orchestration: "Orchestration"
        case .schedules: "Schedules"
        // Upstream's en.ts title for this group is "PR watching" (95cc11ab7b).
        case .changeRequests: "PR watching"
        case .browser: "Browser"
        }
    }

    var hint: String {
        switch self {
        case .orchestration: "Manage workspaces, agents, terminals, and scripts"
        case .schedules: "Create and manage schedules and heartbeats"
        case .changeRequests: "Watch pull requests and merge requests for updates"
        case .browser:
            "Control Paseo browser tabs, including logged-in state. Enable only for agents you trust."
        }
    }
}
#endif
