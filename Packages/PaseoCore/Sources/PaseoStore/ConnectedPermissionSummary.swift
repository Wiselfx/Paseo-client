// Scope summary for the connected-clients card (upstream scope-summary.ts, 914143e8b0).

/// How many permissions a session holds, as the pill reads it.
public enum ConnectedPermissionSummary: Sendable, Hashable {
    case full
    case readOnly
    case count(Int)
}
