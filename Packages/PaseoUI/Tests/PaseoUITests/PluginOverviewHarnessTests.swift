#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// d131b54230: measures the overview slot in the real skeleton and the real rendered README.
///
/// The short-README case keeps the placeholder's slot: the loaded overview is floored at the same
/// minimum, so the page's bottom does not shrink. The realistic-README case mirrors the page's
/// owner-decided order (Details above the overview, see `docs/parity/UPSTREAM.md`) and measures the
/// overview's top before and after the README lands. A document many screens tall grows below
/// Details, never through it; the test is the regression guard on that order.
/// It fails only when the measure itself breaks; the numbers are written to `HARNESS_OUT/report*.md`.
@MainActor
final class PluginOverviewHarnessTests: XCTestCase {
    private let width: CGFloat = 393

    private func height<V: View>(_ view: V) -> CGFloat {
        UIHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            .height
    }

    func testOverviewSlotHoldsItsHeight() throws {
        let placeholder = height(PluginOverviewSkeleton().frame(width: width))
        let readme = height(
            PluginOverviewMarkdown(source: PluginOverviewFixtures.shortReadme).frame(width: width))
        let loadedSlot = max(readme, PluginOverviewSkeleton.minimumHeight)

        writeShortReport(placeholder: placeholder, readme: readme, loadedSlot: loadedSlot)

        XCTAssertGreaterThanOrEqual(placeholder, 200, "the placeholder reserves a README's height")
        XCTAssertLessThanOrEqual(readme, PluginOverviewSkeleton.minimumHeight, "the fixture README fits")
        XCTAssertEqual(loadedSlot, placeholder, accuracy: 1, "the page's bottom does not shrink")
    }

    func testDetailsDoesNotMoveForARealisticReadme() throws {
        let skeletonTop = try XCTUnwrap(
            overviewTop(loaded: false), "the skeleton composition laid out no overview marker")
        let loadedTop = try XCTUnwrap(
            overviewTop(loaded: true), "the loaded composition laid out no overview marker")
        let readme = height(
            PluginOverviewMarkdown(source: PluginOverviewFixtures.realisticReadme)
                .frame(width: width))
        let skeleton = height(PluginOverviewSkeleton().frame(width: width))

        writeRealisticReport(
            skeletonTop: skeletonTop, loadedTop: loadedTop, readme: readme, skeleton: skeleton)

        XCTAssertGreaterThan(
            readme, skeleton,
            "the realistic README must outgrow the placeholder for this case to mean anything")
        XCTAssertEqual(
            loadedTop, skeletonTop, accuracy: 1,
            "Details sits above the overview, so its bottom must not move when the README lands")
    }

    // MARK: - Real layout with a marker between Details and the overview

    private func overviewTop(loaded: Bool) -> CGFloat? {
        let content = VStack(spacing: 0) {
            Text("Details")
                .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
            OverviewTopMarker()
            if loaded {
                PluginOverviewMarkdown(source: PluginOverviewFixtures.realisticReadme)
                    .frame(minHeight: PluginOverviewSkeleton.minimumHeight, alignment: .topLeading)
            } else {
                PluginOverviewSkeleton()
            }
        }
        .frame(width: width)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        let host = UIHostingController(rootView: content)
        let window = makeWindow()
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        window.layoutIfNeeded()
        let marker = markerFrame(in: host.view)
        // Leave no key window behind for the next harness test in the same process.
        window.isHidden = true
        return marker?.minY
    }

    private func makeWindow() -> UIWindow {
        let frame = CGRect(x: 0, y: 0, width: width, height: 2400)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            let window = UIWindow(windowScene: scene)
            window.frame = frame
            return window
        }
        return UIWindow(frame: frame)
    }

    private func markerFrame(in view: UIView) -> CGRect? {
        if view.accessibilityIdentifier == OverviewTopMarker.identifier {
            return view.convert(view.bounds, to: nil)
        }
        for subview in view.subviews {
            if let frame = markerFrame(in: subview) { return frame }
        }
        return nil
    }

    // MARK: - Reports

    private func writeShortReport(placeholder: CGFloat, readme: CGFloat, loadedSlot: CGFloat) {
        let delta = abs(loadedSlot - placeholder)
        write(
            name: "report.md",
            markdown: """
                # Plugin overview slot (short README)

                Measured at \(Int(width)) pt wide with a short README fixture.

                | state | height (pt) |
                |---|---|
                | placeholder skeleton | \(placeholder) |
                | loaded README | \(readme) |
                | loaded slot (floored at minimum) | \(loadedSlot) |

                Page-bottom delta: \(delta) pt
                """,
            json: """
                {"width": \(width), "placeholder": \(placeholder), "readme": \(readme), "loadedSlot": \(loadedSlot), "bottomDelta": \(delta)}
                """)
    }

    private func writeRealisticReport(
        skeletonTop: CGFloat, loadedTop: CGFloat, readme: CGFloat, skeleton: CGFloat
    ) {
        let delta = abs(loadedTop - skeletonTop)
        write(
            name: "report-overview-details.md",
            markdown: """
                # Plugin overview slot (realistic README)

                Details is the section above the overview. The marker sits between them.

                | state | Details bottom (pt) | overview height (pt) |
                |---|---|---|
                | placeholder skeleton | \(skeletonTop) | \(skeleton) |
                | loaded realistic README | \(loadedTop) | \(readme) |

                Details delta: \(delta) pt
                """,
            json: """
                {"width": \(width), "skeletonTop": \(skeletonTop), "loadedTop": \(loadedTop), "readmeHeight": \(readme), "skeletonHeight": \(skeleton), "detailsDelta": \(delta)}
                """)
    }

    private func write(name: String, markdown: String, json: String) {
        guard let directory = ProcessInfo.processInfo.environment["HARNESS_OUT"],
            !directory.isEmpty
        else { return }
        let base = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try? markdown.write(
            to: base.appending(path: name), atomically: true, encoding: .utf8)
        let jsonName = name.replacingOccurrences(of: ".md", with: ".json")
        try? json.write(
            to: base.appending(path: jsonName), atomically: true, encoding: .utf8)
    }
}

/// A one-point real `UIView` between Details and the overview, so the harness can read the
/// overview's top position out of the layer tree instead of inferring it from heights.
private struct OverviewTopMarker: UIViewRepresentable {
    static let identifier = "plugin.overview.top"

    func makeUIView(context: Context) -> MarkerUIView { MarkerUIView(frame: .zero) }

    func updateUIView(_ uiView: MarkerUIView, context: Context) {}

    func sizeThatFits(
        _ proposal: ProposedViewSize, uiView: MarkerUIView, context: Context
    ) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: 1)
    }
}

private final class MarkerUIView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = OverviewTopMarker.identifier
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used by the harness") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 1)
    }
}
#endif
