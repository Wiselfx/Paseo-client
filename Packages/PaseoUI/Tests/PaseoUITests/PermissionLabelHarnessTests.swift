import PaseoKit
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// The approval label is the text the person must read before granting authority. At the largest
/// Dynamic Type size it must wrap in full: the card grows taller than the same card with a short
/// label, instead of ellipsizing the long one to one line.
@MainActor
final class PermissionLabelHarnessTests: XCTestCase {
    func testLongApprovalLabelWrapsAtAccessibility5() {
        let short = cardHeight(label: "Allow")
        let pillShort = pillHeight(label: "Allow")
        let pillLong = pillHeight(label: Self.longLabel)
        let long = cardHeight(
            label: Self.longLabel)
        // A truncated single line would leave both cards the same height. Two extra lines at AX5
        // is a conservative floor for this label.
        XCTAssertGreaterThan(
            long, short + 100,
            "the long approval label did not wrap: short \(short) pt, long \(long) pt; pill short \(pillShort), long \(pillLong)")
    }

    private static let longLabel =
        "Allow Bash to run cargo test --workspace --all-features -- --nocapture in "
        + "/Users/someone/Developer/project with network access"

    private func pillHeight(label: String) -> CGFloat {
        height(
            of: PermissionAnswerButton(
                title: label, variant: .primary, isPending: false, answering: false, action: {})
        )
    }

    private func cardHeight(label: String) -> CGFloat {
        let request = AgentPermissionRequest(
            id: "req-1", provider: "test", name: "Bash", kind: .tool,
            actions: [
                AgentPermissionAction(
                    id: "allow", label: label, behavior: .allow, variant: .primary)
            ])
        return height(
            of: PermissionToolCard(
                request: request, pendingAnswer: nil, onAnswer: { _, _, _ in }))
    }

    /// The rendered height of `content` proposed 393 pt of width at Accessibility 5. The fonts
    /// scale through `UIFontMetrics`, which reads the current UIKit trait collection, so the
    /// render runs with that size current.
    private func height<Content: View>(of content: Content) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        var result: CGFloat = 0
        traits.performAsCurrent {
            let renderer = ImageRenderer(
                content: content.padding(Space.md)
                    .environment(\.dynamicTypeSize, .accessibility5))
            renderer.scale = 1
            renderer.proposedSize = ProposedViewSize(width: 393, height: nil)
            result = renderer.uiImage?.size.height ?? 0
        }
        return result
    }
}
