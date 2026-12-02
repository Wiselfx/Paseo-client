#if canImport(UIKit)
import SwiftUI

/// The muted spinner a sidebar row shows while its worktree archive check runs. It appears after
/// a beat, so a fast local check never flashes (upstream 16b4c0b25c, following 7454db9b0d), and
/// it exists only while the row is pending, so ordinary rows carry no task and no extra state.
struct SidebarArchiveSpinner: View {
    @State private var visible = false

    var body: some View {
        Group {
            if visible {
                ProgressView()
                    .controlSize(.mini)
                    .tint(Palette.secondaryInk)
                    .accessibilityHidden(true)
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            visible = true
        }
    }
}
#endif
