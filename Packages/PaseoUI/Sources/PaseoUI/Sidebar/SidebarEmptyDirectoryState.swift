#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The directory with no rows: an error is a banner with a retry (PLAN §RI 22); a filter that
/// hides everything says so and offers the way back; everything else is the quiet line.
struct SidebarEmptyDirectoryState: View {
    let directory: WorkspaceDirectory
    /// A label or project filter is on, so "no rows" means none match it.
    let isFiltered: Bool
    let onClearFilters: () -> Void
    let onRetry: () -> Void

    var body: some View {
        if let error = directory.error, !isFiltered {
            InlineBanner(.failure, title: error, action: ("Try again", onRetry))
                .padding(.vertical, 24)
        } else if directory.isLoading {
            LoadingState("Loading workspaces…")
                .padding(.vertical, 24)
        } else if isFiltered {
            VStack(spacing: Space.sm) {
                Text("No workspaces match the sidebar filters.")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
                Button("Clear filters", action: onClearFilters)
                    .font(.paseo(.callout))
            }
            .multilineTextAlignment(.center)
            .padding(.vertical, 24)
        } else {
            Text("No workspaces on this host yet.")
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.vertical, 24)
        }
    }
}
#endif
