#if canImport(UIKit)
import Foundation

/// How much of a workspace's CI a sidebar row draws. Three answers rather than a switch, because
/// the icon on its own keeps the state visible while a passing row stops paying for a word on
/// every line. Mirrors upstream `SidebarChecksDisplay`.
enum SidebarChecksDisplay: String, CaseIterable, Identifiable {
    case iconAndText, icon, hidden

    var id: String { rawValue }

    var label: String {
        switch self {
        case .iconAndText: "Icon and text"
        case .icon: "Icon only"
        case .hidden: "Hidden"
        }
    }
}
#endif
