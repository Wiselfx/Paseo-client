#if canImport(UIKit)
import SwiftUI

/// A host row's 8pt status dot, upstream `components/host-status-dot.tsx`: green when online,
/// amber while connecting (a reconnect included) and red when offline. Decorative: the row
/// carries the same state as its accessibility value.
struct HostStatusDot: View {
    let status: HostConnectionStatus

    var body: some View {
        Circle()
            .fill(fill)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    /// Upstream's status tokens: success, warning, danger (one family since 211489c65).
    private var fill: Color {
        switch status {
        case .online: Palette.successInk
        case .connecting: Palette.warning
        case .offline: Palette.failureInk
        }
    }
}
#endif
