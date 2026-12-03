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
    func testLongApprovalLabelWrapsInFull() {
        let short = cardHeight(label: "Allow")
        let long = cardHeight(label: Self.longLabel)
        // A truncated single line would leave both cards the same height. The card is 200 pt
        // wide, the width the same wrap takes at the accessibility sizes, so the label needs
        // several lines; 60 pt is a conservative floor.
        XCTAssertGreaterThan(
            long, short + 60,
            "the long approval label did not wrap: short \(short) pt, long \(long) pt")
    }

    private static let longLabel =
        "Allow Bash to run cargo test --workspace --all-features -- --nocapture in "
        + "/Users/someone/Developer/project with network access"

    private func cardHeight(label: String) -> CGFloat {
        let request = AgentPermissionRequest(
            id: "req-1", provider: "test", name: "Bash", kind: .tool,
            actions: [
                AgentPermissionAction(
                    id: "allow", label: label, behavior: .allow, variant: .primary)
            ])
        let card = PermissionToolCard(
            request: request, pendingAnswer: nil, onAnswer: { _, _, _ in }
        )
        .padding(Space.md)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: 200, height: nil)
        return renderer.uiImage?.size.height ?? 0
    }
}
