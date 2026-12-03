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
        let pill = PermissionAnswerButton(
            title: label, variant: .primary, isPending: false, answering: false, action: {}
        )
        .padding(Space.md)
        .frame(width: 393)
        let host = UIHostingController(rootView: pill)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        return host.view.systemLayoutSizeFitting(
            CGSize(width: 393, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
    }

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
        .frame(width: 393)
        .environment(\.dynamicTypeSize, .accessibility5)
        let host = UIHostingController(rootView: card)
        // The fonts scale through UIFontMetrics, which reads the UIKit trait collection, not the
        // SwiftUI environment: the size has to be set on a window the host is installed in.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        let size = host.view.systemLayoutSizeFitting(
            CGSize(width: 393, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel)
        XCTAssertLessThanOrEqual(size.width, 394, "the card grew wider than the phone")
        return size.height
    }
}
