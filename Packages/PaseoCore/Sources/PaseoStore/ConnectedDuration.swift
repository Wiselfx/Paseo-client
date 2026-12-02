// Connected-session age for the connected-clients card (upstream scope-summary.ts, 914143e8b0).

/// How long a session has been connected.
public enum ConnectedDuration: Sendable, Hashable {
    case justNow
    case minutes(Int)
    case hours(Int)
    case days(Int)
}
