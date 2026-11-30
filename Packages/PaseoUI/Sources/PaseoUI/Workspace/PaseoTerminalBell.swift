#if canImport(UIKit)
import Foundation

/// What the terminal does when a program rings the bell (Settings → Terminal).
enum PaseoTerminalBell: String, CaseIterable {
    /// A soft tap, like the app's other confirmations.
    case soft
    /// The system's warning buzz, which is SwiftTerm's own default.
    case warning
    case off

    static let storageKey = "paseo.terminal.bell"
    static let defaultValue = PaseoTerminalBell.soft

    var label: String {
        switch self {
        case .soft: "Soft tap"
        case .warning: "Warning buzz"
        case .off: "Off"
        }
    }

    static func current(_ defaults: UserDefaults = .standard) -> PaseoTerminalBell {
        defaults.string(forKey: storageKey).flatMap(PaseoTerminalBell.init(rawValue:)) ?? defaultValue
    }
}
#endif
