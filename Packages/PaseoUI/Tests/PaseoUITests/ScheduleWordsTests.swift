import Foundation
import PaseoStore
import Testing
@testable import PaseoUI

struct ScheduleWordsTests {
    /// 2026-01-01T00:00:00Z, a Thursday, before the 9:00 presets fire.
    private let now = Date(timeIntervalSince1970: 1_767_225_600)
    private let utc = TimeZone(identifier: "UTC")!

    private func words(_ expression: String) -> String {
        CronDescription.describe(
            expression: expression, scheduleTimeZone: nil, now: now, deviceTimeZone: utc)
    }

    @Test func everyCadences() {
        #expect(ScheduleWords.cadence(everyMs: 60_000) == "Every minute")
        #expect(ScheduleWords.cadence(everyMs: 300_000) == "Every 5 minutes")
        #expect(ScheduleWords.cadence(everyMs: 3_600_000) == "Every hour")
        #expect(ScheduleWords.cadence(everyMs: 7_200_000) == "Every 2 hours")
        #expect(ScheduleWords.cadence(everyMs: 86_400_000) == "Every day")
        #expect(ScheduleWords.cadence(everyMs: 604_800_000) == "Every week")
        #expect(ScheduleWords.cadence(everyMs: 1_800_000) == "Every 30 minutes")
        #expect(ScheduleWords.cadence(everyMs: 5_400_000) == "Every 90 minutes")
        #expect(ScheduleWords.cadence(everyMs: 172_800_000) == "Every 2 days")
        #expect(ScheduleWords.cadence(everyMs: 45_000) == "Every 45000 ms")
    }

    @Test func hourStepsHaveWords() {
        #expect(words("0 */6 * * *") == "Every 6 hours")
        #expect(words("0 */2 * * *") == "Every 2 hours")
        #expect(words("15 */6 * * *") == "Every 6 hours at :15")
    }

    @Test func presetsDescribeThemselves() {
        // Each preset the editor offers must word the same on the list and detail pages; a
        // preset that fell through to "Custom schedule" would be a self-inflicted defect.
        for preset in CadencePreset.all {
            #expect(words(preset.expression) == preset.label, "preset \(preset.expression)")
        }
    }

    @Test func validation() {
        #expect(CronDescription.isValid(expression: "0 9 * * *"))
        #expect(CronDescription.isValid(expression: "0 9 * * 1-5"))
        #expect(CronDescription.isValid(expression: "0 9 * * MON-FRI"))
        #expect(CronDescription.isValid(expression: "0 */6 * * *"))
        #expect(CronDescription.isValid(expression: "*/15 * * * *"))
        #expect(!CronDescription.isValid(expression: "0 9 * *"))
        #expect(!CronDescription.isValid(expression: "60 * * * *"))
        #expect(!CronDescription.isValid(expression: "*/0 * * * *"))
        #expect(!CronDescription.isValid(expression: "0 9 * * 8"))
        #expect(!CronDescription.isValid(expression: "0 9 0 * *"))
        #expect(!CronDescription.isValid(expression: "gibberish"))
        #expect(!CronDescription.isValid(expression: ""))
        // 0–7 is a legal range (0 and 7 are both Sunday); it normalizes to "all week".
        #expect(CronDescription.isValid(expression: "0 9 * * 0-7"))
    }
}
