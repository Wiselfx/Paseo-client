import Foundation
import PaseoProtocol
import Testing

@testable import PaseoStore

/// Covers `NotificationPreferencesStore`: local normalization, persistence and the registration
/// payload it hands to `HostSettingsStore`.
@Suite @MainActor
struct NotificationPreferencesStoreTests {
    @Test func startsFromTheUpstreamDefaults() throws {
        let store = NotificationPreferencesStore(defaults: try cleanDefaults())
        #expect(store.preferences == .default)
        #expect(store.isEnabled)
        #expect(!store.shouldDeliver(.agent(.finished)))
        #expect(store.shouldDeliver(.agent(.permission)))
    }

    @Test func mutationsPersistAcrossInstances() throws {
        let defaults = try cleanDefaults()
        let store = NotificationPreferencesStore(defaults: defaults)

        store.setEnabled(false)
        store.setEventEnabled(.agentFinished, enabled: true)
        store.setEventEnabled(.terminalNeedsInput, enabled: false)
        store.setPluginsEnabled(false)
        store.setPluginMuted("alpha", muted: true)

        let reloaded = NotificationPreferencesStore(defaults: defaults)
        #expect(!reloaded.isEnabled)
        #expect(reloaded.events.agentFinished)
        #expect(!reloaded.events.terminalNeedsInput)
        #expect(!reloaded.plugins.enabled)
        #expect(reloaded.plugins.muted == ["alpha"])
    }

    @Test func pluginMuteListStaysNormalized() throws {
        let store = NotificationPreferencesStore(defaults: try cleanDefaults())

        store.setPluginMuted("  beta  ", muted: true)
        store.setPluginMuted("alpha", muted: true)
        store.setPluginMuted("beta", muted: true)
        #expect(store.plugins.muted == ["alpha", "beta"], "trimmed, unique, sorted")

        store.setPluginMuted("", muted: true)
        #expect(store.plugins.muted == ["alpha", "beta"], "a blank id is ignored")

        store.setPluginMuted("alpha", muted: false)
        #expect(store.plugins.muted == ["beta"])
        #expect(store.isPluginMuted("beta"))
    }

    @Test func shouldDeliverTracksTheStoreValues() throws {
        let store = NotificationPreferencesStore(defaults: try cleanDefaults())
        #expect(store.shouldDeliver(.plugin(pluginId: "alpha")))

        store.setPluginMuted("alpha", muted: true)
        #expect(!store.shouldDeliver(.plugin(pluginId: "alpha")))

        store.setEnabled(false)
        #expect(!store.shouldDeliver(.agent(.permission)))
        #expect(!store.shouldDeliver(.terminal(.needsInput)))
    }

    @Test func registrationAttachesPreferencesOnlyWhenSupported() throws {
        let defaults = try cleanDefaults()
        let store = NotificationPreferencesStore(defaults: defaults)
        store.setEventEnabled(.agentFinished, enabled: true)

        let legacy = store.registration(token: "token-1", supportsPreferences: false)
        #expect(legacy.token == "token-1")
        #expect(legacy.preferences == nil, "old daemons get a token-only registration")

        let capable = store.registration(token: "token-1", supportsPreferences: true)
        #expect(capable.preferences == store.preferences)
    }

    /// A private, empty UserDefaults domain so tests never touch the real settings, and tests do
    /// not see each other's state.
    private func cleanDefaults() throws -> UserDefaults {
        let name = "NotificationPreferencesStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
