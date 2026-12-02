#if canImport(UIKit)
import SwiftUI
import Testing
import UIKit

@testable import PaseoUI

/// d131b54230: the overview slot is document-proportioned while the README loads. The overview is
/// the listing page's last section (below Details; the page order is an owner decision recorded in
/// `docs/parity/UPSTREAM.md`), so a long README's growth cannot move Details; the shared minimum
/// keeps a short README from shrinking the page's bottom.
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

    @Test func detailsDoNotMoveForAShortReadme() {
        let placeholder = height(PluginOverviewSkeleton().frame(width: 320))
        let readme = height(
            PluginOverviewMarkdown(source: PluginOverviewFixtures.shortReadme)
                .frame(width: 320))
        // The page floors both the placeholder and the loaded overview at the same minimum, so a
        // short README holds the exact same slot instead of shrinking the page's bottom.
        let loadedSlot = max(readme, PluginOverviewSkeleton.minimumHeight)
        #expect(abs(loadedSlot - placeholder) <= 1)
        #expect(readme <= PluginOverviewSkeleton.minimumHeight)
    }

    @Test func aRealisticReadmeIsTallerThanThePlaceholder() {
        let placeholder = height(PluginOverviewSkeleton().frame(width: 320))
        let readme = height(
            PluginOverviewMarkdown(source: PluginOverviewFixtures.realisticReadme)
                .frame(width: 320))
        // A document is many screens tall, so no fixed placeholder can match it. The listing page
        // therefore puts Details above the overview: growth below Details cannot move it.
        #expect(readme > placeholder)
        #expect(readme > PluginOverviewSkeleton.minimumHeight)
    }
}
#endif
