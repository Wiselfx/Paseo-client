import Foundation
import PaseoProtocol

// Scope and duration formatting for the connected-clients card, ported from upstream
// `packages/app/src/devices/scope-summary.ts` and the label helpers in
// `connected-devices-view.tsx` (914143e8b0).

/// How many permissions a session holds, as the pill reads it.
public enum ConnectedPermissionSummary: Sendable, Hashable {
    case full
    case readOnly
    case count(Int)
}

/// How long a session has been connected.
public enum ConnectedDuration: Sendable, Hashable {
    case justNow
    case minutes(Int)
    case hours(Int)
    case days(Int)
}

public enum ConnectedClientsFormat {
    private static let readOnlyPermissions: Set<String> = ["daemon.read", "workspace.read"]

    /// Full access when every daemon permission is held; read-only when the only permissions are
    /// reads; otherwise the number of distinct scopes (upstream `summarizePermissions`).
    public static func summarize(_ permissions: [DaemonPermission])
        -> ConnectedPermissionSummary
    {
        let unique = Set(permissions.map(\.wireValue))
        if unique.count >= DaemonPermission.all.count { return .full }
        if !unique.isEmpty && unique.isSubset(of: readOnlyPermissions) { return .readOnly }
        return .count(unique.count)
    }

    public static func scopeLabel(_ summary: ConnectedPermissionSummary) -> String {
        switch summary {
        case .full: "Full access"
        case .readOnly: "Read-only"
        case .count(0): "None"
        case .count(1): "1 scope"
        case .count(let count): "\(count) scopes"
        }
    }

    /// Elapsed whole minutes/hours/days, floored; nil for an unreadable timestamp
    /// (upstream `formatConnectedDuration`).
    public static func duration(_ iso: String?, now: Date = .now) -> ConnectedDuration? {
        guard let iso, let date = PaseoDate.parse(iso) else { return nil }
        let seconds = max(0, Int(now.timeIntervalSince(date).rounded(.down)))
        if seconds < 60 { return .justNow }
        let minutes = seconds / 60
        if minutes < 60 { return .minutes(minutes) }
        let hours = minutes / 60
        if hours < 24 { return .hours(hours) }
        return .days(hours / 24)
    }

    public static func durationLabel(_ duration: ConnectedDuration) -> String {
        switch duration {
        case .justNow: "Just now"
        case .minutes(let count): "\(count)m ago"
        case .hours(let count): "\(count)h ago"
        case .days(let count): "\(count)d ago"
        }
    }

    public static func transportLabel(
        _ transport: DaemonSessionTransport, viaHostName: String? = nil
    ) -> String {
        switch transport {
        case .localIPC, .local: "Local"
        case .tailscale: "Tailscale"
        case .relay: "Relay"
        case .hub: "Hub"
        case .via: viaHostName.map { "Via \($0)" } ?? "Via host"
        case .direct: "Direct"
        case .unknown(let raw): raw
        }
    }

    /// The client kind as the row names it, preferring the platform when it is specific.
    public static func clientKindLabel(
        _ type: DaemonClientType, platform: String?
    ) -> String {
        if platform == "ios" { return "iOS" }
        if platform == "android" { return "Android" }
        if platform == "macos" || platform == "linux" || platform == "windows" {
            return "Desktop"
        }
        if type == .browser || platform == "web" { return "Web" }
        switch type {
        case .mobile: return "Mobile"
        case .hub: return "Hub"
        case .cli: return "CLI"
        case .mcp: return "MCP"
        case .browser: return "Web"
        case .unknown(let raw): return raw
        }
    }

    /// The row's hint: transport, then the client kind with its version.
    public static func sessionHint(
        _ session: DaemonSessionSummary, viaHostName: String? = nil
    ) -> String {
        let transport = transportLabel(session.transport, viaHostName: viaHostName)
        let kind = clientKindLabel(session.clientType, platform: session.platform)
        let detail = session.appVersion.map { "\(kind) \($0)" } ?? kind
        return detail == transport ? transport : "\(transport) · \(detail)"
    }
}
