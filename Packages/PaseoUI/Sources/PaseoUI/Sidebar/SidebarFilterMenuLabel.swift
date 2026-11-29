#if canImport(UIKit)
import SwiftUI

/// A submenu row that says whether the filter it opens is narrowing the sidebar. Upstream's menu
/// carries the same indicator dot (`indicator={resolvedProjectFilters.length > 0}`); without it a
/// filtered list reads as workspaces having gone missing.
struct SidebarFilterMenuLabel: View {
    let title: String
    let systemImage: String
    let isActive: Bool

    var body: some View {
        HStack(spacing: 6) {
            Label(title, systemImage: systemImage)
            if isActive {
                Image(systemName: "circle.fill")
                    .font(.system(size: 5))
                    .foregroundStyle(Palette.secondaryInk)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: isActive ? "Filter active" : ""))
    }
}
#endif
