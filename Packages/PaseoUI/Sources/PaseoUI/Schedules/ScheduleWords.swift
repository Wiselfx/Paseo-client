import Foundation

/// Words for an interval cadence (`.every(ms:)`), the one cadence Paseo explains for itself.
/// Cron wording lives beside its parser in `PaseoStore.CronDescription`, so the editor's validity
/// check and the list's wording share one grammar.
enum ScheduleWords {
    /// The cadence line for an interval cadence, shown on list rows and the detail page.
    static func cadence(everyMs: Int) -> String {
        let minute = 60_000
        let hour = 60 * minute
        let day = 24 * hour
        let week = 7 * day

        func every(_ count: Int, _ unit: String) -> String {
            count == 1 ? "Every \(unit)" : "Every \(count) \(unit)s"
        }

        switch everyMs {
        case minute: return "Every minute"
        case hour: return "Every hour"
        case day: return "Every day"
        case week: return "Every week"
        default: break
        }
        if everyMs % week == 0, everyMs / week >= 2 { return every(everyMs / week, "week") }
        if everyMs % day == 0, everyMs / day >= 2 { return every(everyMs / day, "day") }
        if everyMs % hour == 0, everyMs / hour >= 2 { return every(everyMs / hour, "hour") }
        if everyMs % minute == 0, everyMs / minute >= 2 { return every(everyMs / minute, "minute") }
        return "Every \(everyMs) ms"
    }
}
