import Foundation
import Observation
import PaseoKit
import PaseoProtocol

// The host's Tailscale row: its reachability on the tailnet, the address another device adds,
// and the switch that adds or removes the tailnet listener.
//
// Source: packages/app/src/devices/tailscale-row.tsx, `tailscale-state.ts`, `tailscale-hint.ts`.
// The row polls `daemon.get_status.request` every 2 s while it is on screen and on returning to
// the app (upstream `refetchInterval: 2_000`, `refetchOnWindowFocus: true`); a manual Refresh
// shares the same request but keeps its own error so a background poll never flickers the button.
//
// Turning Tailscale off over the connection it would cut asks first. The host answers
// `confirmationRequired: true` when it needs the question; repeat with `confirmed: true`.

/// Why the row shows an error line. Upstream `TailscaleErrorKey`.
public enum TailscaleError: Sendable, Equatable {
    case turnOn
    case turnOff
    case status

    public var message: String {
        switch self {
        case .turnOn: "Could not turn on Tailscale"
        case .turnOff: "Could not turn off Tailscale"
        case .status: "Could not check Tailscale"
        }
    }
}

@MainActor @Observable
public final class TailscaleStore {
    /// The host's last reported status. Nil until the first successful read.
    public private(set) var status: TailscaleStatus?
    /// `server_info.features.tailscale`: the host can add and remove its tailnet listener.
    public private(set) var supportsTailscale = false
    /// A `server_info` has arrived, so `supportsTailscale` reflects the host rather than "unknown".
    public private(set) var hasServerInfo = false
    /// The socket is `.connected`. Upstream drops the whole control while the host is offline.
    public private(set) var isHostOnline = false
    /// When `status` last came from the host. A refresh error submitted before it is stale.
    public private(set) var statusUpdatedAt: Date?
    /// The last automatic status read failed. Kept apart from a manual refresh failure.
    public private(set) var statusError = false
    /// A manual refresh is in flight (the refresh button shows its spinner).
    public private(set) var isRefreshing = false
    /// A toggle or confirmed toggle is in flight.
    public private(set) var isChanging = false

    private let client: any DaemonClient
    /// Bumped whenever a toggle, a manual refresh, or a connection change starts. A background
    /// poll that began under an older epoch did not see that event, so its answer is stale and is
    /// discarded. Upstream cancels the in-flight status query before each mutation
    /// (`queryClient.cancelQueries`, `tailscale-row.tsx`).
    private var statusEpoch = 0
    private var refreshError = false
    private var refreshSubmittedAt: Date?
    private var changeError = false
    private var changeErrorEnabled: Bool?
    private var changePendingEnabled: Bool?

    public init(client: any DaemonClient) {
        self.client = client
    }

    // MARK: Capability

    public func serverInfoChanged(_ info: ServerInfo?) {
        hasServerInfo = info != nil
        supportsTailscale = info?.hasFeature("tailscale") ?? false
    }

    /// Socket state. Upstream renders the control only while the host is `online`; offline the row
    /// shows "Host is not connected" and no switch, so a tap cannot fail against a dead socket.
    internal func handle(connection state: ConnectionState) {
        switch state {
        case .connected: isHostOnline = true
        case .idle, .connecting, .reconnecting, .failed: isHostOnline = false
        }
        // An in-flight read belongs to the socket that just went away (or to the moment before
        // this one came up); never let it land on the new connection's state.
        statusEpoch &+= 1
    }

    // MARK: Reads

    /// The row's hint. While there is no status yet it is the generic one; the error line says
    /// why the read failed (upstream `describeTailscale` plus the query error).
    public var hint: String {
        status?.hint ?? "Direct over your tailnet, enter an address"
    }

    /// One background read, on the 2 s poll or when the page returns. Failures are reported
    /// through `statusError` (which only shows when there is no status to show).
    public func pollStatus() async {
        guard supportsTailscale, !isBusy else { return }
        let epoch = statusEpoch
        do {
            let response = try await client.send(DaemonGetStatusRequest(includeProviders: false))
            // A toggle, refresh, or reconnect happened while this read was in flight; its
            // answer predates them, so it must not overwrite the newer state.
            guard epoch == statusEpoch else { return }
            guard let tailscale = response.tailscale else {
                statusError = true
                return
            }
            apply(tailscale)
        } catch {
            guard epoch == statusEpoch else { return }
            statusError = true
        }
    }

    /// The explicit Refresh button. A failure is surfaced even when an older status is loaded,
    /// until a newer status replaces it (upstream `refreshError`/`refreshSubmittedAt`).
    public func refreshStatus() async {
        guard supportsTailscale, !isBusy else { return }
        statusEpoch &+= 1
        isRefreshing = true
        refreshError = false
        refreshSubmittedAt = Date()
        // Upstream's Refresh resets the change mutation first (`resetChange`).
        changeError = false
        changeErrorEnabled = nil
        defer { isRefreshing = false }
        do {
            let response = try await client.send(DaemonGetStatusRequest(includeProviders: false))
            guard let tailscale = response.tailscale else {
                refreshError = true
                return
            }
            apply(tailscale)
        } catch {
            refreshError = true
        }
    }

    /// Applies the toggle. Returns true when the host asked for confirmation: turning Tailscale
    /// off would cut the connection this request arrived on, so nothing changed yet.
    /// Upstream repeats the question over the status the host just reported.
    @discardableResult
    public func setEnabled(_ enabled: Bool, confirmed: Bool) async -> Bool {
        guard supportsTailscale, !isBusy else { return false }
        statusEpoch &+= 1
        isChanging = true
        changeError = false
        changeErrorEnabled = nil
        changePendingEnabled = enabled
        // The host's answer settles the status; a stale manual-refresh error must not outlive it.
        refreshError = false
        defer {
            isChanging = false
            changePendingEnabled = nil
        }
        do {
            let response = try await client.send(
                DaemonTailscaleSetRequest(enabled: enabled, confirmed: confirmed))
            apply(response.tailscale)
            return response.confirmationRequired
        } catch {
            changeError = true
            changeErrorEnabled = enabled
            return false
        }
    }

    private func apply(_ tailscale: TailscaleStatus) {
        status = tailscale
        statusUpdatedAt = Date()
        statusError = false
    }

    // MARK: Derived control state

    /// Upstream `resolveSwitchValue`: a pending change shows where it is going, so a tap answers
    /// at once; otherwise `.waiting` already reads as on.
    public var value: Bool? {
        if isChanging { return changePendingEnabled }
        guard let status else { return nil }
        return status.state == .on || status.state == .waiting
    }

    /// Upstream `shouldShowRefresh`.
    public var showRefresh: Bool {
        guard let status else { return statusError || refreshError || isRefreshing }
        return status.state == .unavailable || status.state == .waiting
    }

    /// The switch keeps its space while the first status is loading (`showSwitch`), but a failed
    /// initial read shows Refresh alone instead of an empty spacer.
    public var showSwitch: Bool {
        status != nil || !showRefresh
    }

    public var switchDisabled: Bool {
        guard let status else { return true }
        return status.state == .unavailable || status.lockedBy != nil || isBusy
    }

    public var refreshDisabled: Bool { isBusy }

    /// Tailscale is not running on the host; offer the download page.
    public var showInstallLink: Bool { status?.state == .unavailable }

    public var address: String? {
        guard let status, status.state == .on, value == true else { return nil }
        return status.address
    }

    /// Upstream `resolveErrorKey`: a toggle failure names the direction; a manual refresh failure
    /// shows until a newer status arrives; an initial status failure shows while there is no status.
    public var error: TailscaleError? {
        if changeError { return changeErrorEnabled == true ? .turnOn : .turnOff }
        if refreshError, (refreshSubmittedAt ?? .distantPast) >= (statusUpdatedAt ?? .distantPast) {
            return .status
        }
        if !isRefreshing, statusError, status == nil { return .status }
        return nil
    }

    /// A tap waits for the host's answer to the one before it (upstream `busy`).
    private var isBusy: Bool { isChanging || isRefreshing }
}
