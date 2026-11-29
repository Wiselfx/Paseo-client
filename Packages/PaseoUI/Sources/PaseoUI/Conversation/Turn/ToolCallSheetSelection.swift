#if canImport(UIKit)
import Foundation
import PaseoStore

/// The value a compact tool step hands to `.sheet(item:)`: the sheet's title and the calls it
/// shows. A fresh identity per tap lets the same step open the sheet again after it closes.
struct ToolCallSheetSelection: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let calls: [ToolCall]
}
#endif
