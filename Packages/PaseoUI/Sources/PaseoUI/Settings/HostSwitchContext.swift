#if canImport(UIKit)
import Foundation
import Observation
import SwiftUI

/// The saved daemons and what to do with them, injected by the app so the sidebar footer and
/// Settings → Hosts can switch without the shell knowing how hosts get switched. Nil in this
/// environment means those surfaces quietly render nothing extra.
@MainActor @Observable
public final class HostSwitchContext {
    public private(set) var hosts: [HostSwitchEntry] = []
    public var switchTo: (UUID) -> Void = { _ in }
    public var addHost: () -> Void = {}
    public var forgetHost: (UUID) -> Void = { _ in }
    public var renameHost: (UUID, String) -> Void = { _, _ in }
    /// Removes one saved connection route from a host (ST11), upstream `removeConnection`.
    /// The app drops the host when this was its last route.
    public var removeRoute: (UUID, String) -> Void = { _, _ in }
    /// Round-trip latency in milliseconds for a route, measured on demand through the live
    /// socket (ST11). This client holds one connection at a time, so only the current host's
    /// active route can answer; every other route returns nil and shows "—".
    public var measureRouteLatency: (UUID, String) async -> Double? = { _, _ in nil }
    /// The live connection status behind a saved host's dot (SA48). The app owns the only
    /// connection, so it answers for the current host and reports the rest as offline. The app
    /// reads its phase and the session's connection inside this closure while a row draws, so
    /// Observation refreshes the dot on a reconnect.
    public var hostStatus: (UUID) -> HostConnectionStatus = { _ in .offline }

    public init() {}

    /// Replaces the list; publishes only on real change.
    public func update(hosts: [HostSwitchEntry]) {
        guard hosts != self.hosts else { return }
        self.hosts = hosts
    }

    public var currentEntry: HostSwitchEntry? {
        hosts.first(where: \.isCurrent)
    }
}
extension EnvironmentValues {
    @Entry public var hostSwitch: HostSwitchContext?
}
#endif
