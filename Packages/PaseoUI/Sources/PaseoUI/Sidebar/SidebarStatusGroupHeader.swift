#if canImport(UIKit)
import SwiftUI

/// The status-group header: the bucket's glyph and label, collapsible like a project row.
///
/// Upstream shows the bucket glyph rather than a chevron, and only swaps to the chevron while
/// the pointer hovers the row; on a touch screen the glyph always stands for the bucket.
struct SidebarStatusGroupHeader: View {
    let bucket: SidebarStatusBucket
    let collapsed: Bool
    let onToggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion), onToggle)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: bucket.symbol)
                    .font(.glyph(.small))
                    .foregroundStyle(bucket.tint)
                    .accessibilityHidden(true)
                Text(bucket.title)
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.top, 18)
            .padding(.bottom, 6)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(bucket.title) group")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .paseoFeedback(.selection, trigger: collapsed)
    }
}
#endif
