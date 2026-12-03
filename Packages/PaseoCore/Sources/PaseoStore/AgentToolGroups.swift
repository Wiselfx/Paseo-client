// The four tool-group switches as the host holds them (upstream tool-groups.ts, 95cc11ab7b).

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
