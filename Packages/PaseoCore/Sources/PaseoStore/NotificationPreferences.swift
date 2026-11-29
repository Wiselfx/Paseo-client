import Foundation
import Observation
import PaseoProtocol

/// Per-device notification preferences: persisted locally, changed from Settings and synced to the
/// daemon with the push token so the daemon decides push delivery from the same values.
///
/// The store owns normalization (upstream `normalizeNotificationPreferences`) and the local
/// `shouldDeliverNotification` decision the app uses for its own notifications. Registration rides
/// `HostSettingsStore.registerPushToken`, which drops the payload on daemons that do not advertise
/// `features.pushNotificationPreferences` (COMPAT, daemon v0.18.0).
///
/// Upstream source: protocol/src/notification-preferences.ts, app/src/components/settings/
/// notifications-model.ts and app/src/push-notifications/internal/subscriptions.ts.
@MainActor @Observable
public final class NotificationPreferencesStore {
    /// UserDefaults key holding the normalized preferences as JSON.
    public static let storageKey = "paseo.notifications.preferences"

    /// The current preferences. Always normalized: every field present, muted ids sorted.
    public private(set) var preferences: NotificationPreferences

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preferences = Self.load(from: defaults)
    }

    public var isEnabled: Bool { preferences.enabled }
    public var events: NotificationPreferences.Events { preferences.events }
    public var plugins: NotificationPreferences.Plugins { preferences.plugins }

    // MARK: Mutations

    /// Sets the master switch. When off, no notification of any kind is delivered.
    public func setEnabled(_ enabled: Bool) {
        mutate { $0.enabled = enabled }
    }

    /// Sets one per-event switch, leaving the rest untouched.
    public func setEventEnabled(_ event: NotificationEvent, enabled: Bool) {
        mutate {
            switch event {
            case .agentPermission: $0.events.agentPermission = enabled
            case .agentError: $0.events.agentError = enabled
            case .agentFinished: $0.events.agentFinished = enabled
            case .terminalNeedsInput: $0.events.terminalNeedsInput = enabled
            case .terminalFinished: $0.events.terminalFinished = enabled
            }
        }
    }

    /// Sets the plugin-notification master switch. Plugin ids stay muted even while it is off.
    public func setPluginsEnabled(_ enabled: Bool) {
        mutate { $0.plugins.enabled = enabled }
    }

    /// Mutes or unmutes one plugin on this device. A blank id is ignored.
    public func setPluginMuted(_ pluginId: String, muted: Bool) {
        let id = pluginId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        mutate {
            var ids = Set($0.plugins.muted)
            if muted {
                ids.insert(id)
            } else {
                ids.remove(id)
            }
            $0.plugins.muted = NotificationPreferences.Plugins.normalized(Array(ids))
        }
    }

    public func isPluginMuted(_ pluginId: String) -> Bool {
        preferences.plugins.muted.contains(pluginId)
    }

    // MARK: Delivery

    /// Whether this device should deliver the event, matching upstream `shouldDeliverNotification`.
    public func shouldDeliver(_ target: NotificationDeliveryKind) -> Bool {
        preferences.shouldDeliver(target)
    }

    // MARK: Host sync

    /// The registration this store would send. Preferences are attached only when the host
    /// advertises `features.pushNotificationPreferences`; older daemons get a token-only message.
    public func registration(
        token: String, supportsPreferences: Bool
    ) -> RegisterPushToken {
        RegisterPushToken(token: token, preferences: supportsPreferences ? preferences : nil)
    }

    /// Sends the current preferences with the push token through the host's push path. Safe to call
    /// on every connect and after every change: the daemon replaces the copy stored with the token.
    public func sync(to hostSettings: HostSettingsStore, token: String) async {
        await hostSettings.registerPushToken(token, preferences: preferences)
    }

    // MARK: Persistence

    private func mutate(_ change: (inout NotificationPreferences) -> Void) {
        var next = preferences
        change(&next)
        // Re-normalize after every change so muted ids stay trimmed, unique and sorted.
        next.plugins.muted = NotificationPreferences.Plugins.normalized(next.plugins.muted)
        preferences = next
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private static func load(from defaults: UserDefaults) -> NotificationPreferences {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(NotificationPreferences.self, from: data)
        else {
            return .default
        }
        return decoded
    }
}

/// The five per-event switches, in upstream `EVENT_KEYS` order.
public enum NotificationEvent: String, Sendable, Hashable, CaseIterable {
    case agentPermission
    case agentError
    case agentFinished
    case terminalNeedsInput
    case terminalFinished
}
