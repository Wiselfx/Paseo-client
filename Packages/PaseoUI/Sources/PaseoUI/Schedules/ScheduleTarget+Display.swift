#if canImport(UIKit)
import PaseoStore

extension ScheduleTarget {
    /// The stored new-agent config, when the target creates a fresh agent each run.
    var newAgentConfig: ScheduleNewAgentConfig? {
        if case .newAgent(let config) = self { return config }
        return nil
    }

    /// The agent id when the target prompts an existing agent (a heartbeat).
    var agentId: String? {
        switch self {
        case .agent(let agentId), .selfAgent(let agentId): agentId
        default: nil
        }
    }
}
#endif
