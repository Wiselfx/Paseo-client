#if canImport(UIKit)
import Foundation
import PaseoStore

/// An ISO-8601 instant ("2026-11-09T07:30:00Z") in the device's date and time style, or "—".
@MainActor func scheduleTimestamp(_ iso: String?) -> String {
    guard let iso, let date = PaseoDate.parse(iso) else { return "—" }
    return PaseoFormat.dateTime(date)
}

/// "in 3 hr.", "Tomorrow at 09:00" for a next-run caption; "Not scheduled" when missing. The
/// relative part comes from the system formatter, so units and plurals follow the locale.
@MainActor func scheduleNextRun(_ iso: String?) -> String {
    guard let iso, let date = PaseoDate.parse(iso) else { return "Not scheduled" }
    let seconds = date.timeIntervalSinceNow
    if seconds < 0 { return "Overdue" }
    if seconds < 86_400 { return date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)) }
    let days = Int(seconds / 86_400)
    return days == 1
        ? "Tomorrow at \(PaseoFormat.time(date))"
        : "\(date.formatted(.relative(presentation: .numeric, unitsStyle: .wide))) · \(PaseoFormat.dateTime(date))"
}

/// A run's length in at most two units, so a two-hour run reads "2h 5m" instead of "120m".
func scheduleDuration(_ start: String, _ end: String?) -> String {
    guard let startDate = PaseoDate.parse(start) else { return "—" }
    let endDate = end.flatMap(PaseoDate.parse) ?? .now
    let seconds = max(0, endDate.timeIntervalSince(startDate))
    if seconds < 1 { return "<1s" }
    return DurationText.short(seconds)
}
#endif
