#if canImport(UIKit)
import PaseoStore
import SwiftUI

// MARK: - Editor page

struct CadencePreset: Hashable {
    let label: String
    let expression: String

    /// Each label is how `CronDescription` words the same expression, so a preset the app offers
    /// never shows up as "Custom schedule" on the list or the detail hero.
    static let all: [CadencePreset] = [
        .init(label: "Daily at 9:00 AM", expression: "0 9 * * *"),
        .init(label: "Weekdays at 9:00 AM", expression: "0 9 * * 1-5"),
        .init(label: "Every Monday at 9:00 AM", expression: "0 9 * * 1"),
        .init(label: "Monthly on the 1st at 9:00 AM", expression: "0 9 1 * *"),
        .init(label: "Hourly at :00", expression: "0 * * * *"),
        .init(label: "Every 6 hours", expression: "0 */6 * * *"),
    ]
}
#endif
