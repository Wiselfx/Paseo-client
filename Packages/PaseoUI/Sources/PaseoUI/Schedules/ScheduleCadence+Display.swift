#if canImport(UIKit)
import Foundation
import PaseoStore

extension ScheduleCadence {
    /// The cadence line for the list: human words in the device time zone, never the raw expression.
    /// Views pass `@Environment(\.timeZone)` and compute it once per body, since each call runs the
    /// next-occurrence calendar math.
    func words(now: Date = .now, timeZone: TimeZone = .current) -> String {
        switch self {
        case .every(let everyMs): ScheduleWords.cadence(everyMs: everyMs)
        case .cron(let expression, let timezone):
            CronDescription.describe(
                expression: expression, scheduleTimeZone: timezone, now: now,
                deviceTimeZone: timeZone)
        case .unknown: CronDescription.custom
        }
    }

    /// The raw expression for the detail page only, when the cadence has no human words.
    func detailRawExpression(now: Date = .now, timeZone: TimeZone = .current) -> String? {
        switch self {
        case .every: nil
        case .cron(let expression, let timezone):
            CronDescription.isCustom(
                expression: expression, scheduleTimeZone: timezone, now: now,
                deviceTimeZone: timeZone) ? expression : nil
        case .unknown(let raw): raw
        }
    }

    /// The schedule's own time zone, shown in the detail page only.
    var scheduleTimeZone: String? {
        switch self {
        case .cron(_, let timezone): timezone?.isEmpty == false ? timezone : nil
        case .every, .unknown: nil
        }
    }

    /// The detail-page cadence line: the list words plus the schedule time zone, when present.
    func detailWords(now: Date = .now, timeZone: TimeZone = .current) -> String {
        let line = words(now: now, timeZone: timeZone)
        guard let scheduleTimeZone else { return line }
        return "\(line) · \(scheduleTimeZone)"
    }
}
#endif
