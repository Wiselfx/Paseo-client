#if canImport(UIKit)
import SwiftUI
import Testing
import UIKit

@testable import PaseoUI

/// d131b54230: the overview slot is document-proportioned while the README loads, and the
/// Details section keeps its place once a short README arrives.
@MainActor
struct PluginOverviewSkeletonTests {
    private func height<V: View>(_ view: V, width: CGFloat = 320) -> CGFloat {
        UIHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            .height
    }

    @Test func placeholderReservesDocumentHeight() {
        #expect(PluginOverviewSkeleton.minimumHeight >= 200)
        let placeholder = height(PluginOverviewSkeleton().frame(width: 320))
        #expect(abs(placeholder - PluginOverviewSkeleton.minimumHeight) <= 1)
    }

    @Test func detailsDoNotMoveForATypicalReadme() {
        let placeholder = height(PluginOverviewSkeleton().frame(width: 320))
        let readme = height(
            PluginOverviewMarkdown(
                source:
                    "# Demo\n\nA small plugin that does one thing well.\n\n## Install\n\nRun the command."
            )
            .frame(width: 320))
        // The page floors both the placeholder and the loaded overview at the same minimum, so a
        // README that fits the skeleton holds the exact same slot and Details never moves.
        let loadedSlot = max(readme, PluginOverviewSkeleton.minimumHeight)
        #expect(abs(loadedSlot - placeholder) <= 1)
        #expect(readme <= PluginOverviewSkeleton.minimumHeight)
    }
}
#endif
