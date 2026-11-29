#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore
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
    /// Settings-only session for a saved host (ST13): Settings must be able to read and edit a
    /// host's config without switching the workspace's connection. The app opens an auxiliary
    /// connection for the host and returns its session; nil when the host is gone or unreachable.
    /// Never switches the live session.
    public var settingsSession: (UUID) async -> HostSession? = { _ in nil }
    /// Closes the settings-only sessions opened through `settingsSession`, called when the
    /// Settings sheet is dismissed so they live for the visit that needed them and no longer.
    /// Never touches the live/workspace session.
    public var endSettingsSessions: () -> Void = {}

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
