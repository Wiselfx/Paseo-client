#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore

/// The device's usage preferences, shared by every usage surface: the sidebar summary, the Usage
/// sheet and Settings → Host → Usage.
///
/// One `@Observable` store rather than a value copied per surface, so a pin, an arrangement or a
/// turned-off account made in Settings is already in effect when the sheet or the footer next
/// draws. Stored as one JSON blob in `UserDefaults`; a decode failure (a build that wrote a shape
/// this one cannot read) falls back to the defaults rather than mixing half a selection.
@MainActor @Observable
final class UsagePreferencesStore {
    static let shared = UsagePreferencesStore()

    private enum Storage {
        static let key = "paseo.usage.preferences"
    }

    private(set) var preferences: UsagePreferences
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Storage.key),
            let decoded = try? JSONDecoder().decode(UsagePreferences.self, from: data)
        {
            preferences = decoded
        } else {
            preferences = .defaults
        }
    }

    // MARK: - Reads

    func arranged(_ reports: [UsageReportEntry]) -> [UsageReportEntry] {
        preferences.arranged(reports)
    }

    func reportsOn(_ reports: [UsageReportEntry]) -> [UsageReportEntry] {
        preferences.reportsOn(reports)
    }

    func isCardOn(_ entry: UsageReportEntry) -> Bool {
        preferences.isCardOn(entry)
    }

    func effectivePins(_ reports: [UsageReportEntry]) -> [UsagePin] {
        preferences.effectivePins(reports)
    }

    /// The windows of one report's source that the sidebar draws. A pin matches every account of
    /// the source, so this is a per-source set, not a per-report one.
    func pinnedWindowIds(sourceId: String, reports: [UsageReportEntry]) -> Set<String> {
        Set(
            preferences.effectivePins(reports).filter { $0.sourceId == sourceId }.map(\.windowId))
    }

    // MARK: - Writes

    func setDisplayAs(_ value: UsageDisplayAs) {
        update { $0.setDisplayAs(value) }
    }

    func togglePin(_ pin: UsagePin, reports: [UsageReportEntry]) {
        update { $0.togglePin(pin, reports: reports) }
    }

    func setCardOn(_ reportId: String, on: Bool) {
        update { $0.setCardOn(reportId, on: on) }
    }

    func arrangeCards(moved: String, after: [String]) {
        update { $0.arrangeCards(moved: moved, after: after) }
    }

    /// Copy, mutate and assign, so the observable stored property always changes identity and the
    /// surfaces watching it re-evaluate.
    private func update(_ change: (inout UsagePreferences) -> Void) {
        var next = preferences
        change(&next)
        guard next != preferences else { return }
        preferences = next
        guard let data = try? JSONEncoder().encode(next) else { return }
        defaults.set(data, forKey: Storage.key)
    }
}
#endif
