#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// d131b54230: measures the overview slot in the real skeleton and the real rendered README.
/// The placeholder is document-proportioned, and flooring the loaded README at the same minimum
/// holds the slot so the Details section below cannot move. It fails only when the measure itself
/// breaks; the numbers are written to `HARNESS_OUT/report.md`.
@MainActor
final class PluginOverviewHarnessTests: XCTestCase {
    private let width: CGFloat = 393
    private let fixture =
        "# Demo\n\nA small plugin that does one thing well.\n\n## Install\n\nRun the command."

    private func height<V: View>(_ view: V) -> CGFloat {
        UIHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            .height
    }

    func testOverviewSlotHoldsItsHeight() throws {
        let placeholder = height(PluginOverviewSkeleton().frame(width: width))
        let readme = height(PluginOverviewMarkdown(source: fixture).frame(width: width))
        let loadedSlot = max(readme, PluginOverviewSkeleton.minimumHeight)

        writeReport(placeholder: placeholder, readme: readme, loadedSlot: loadedSlot)

        XCTAssertGreaterThanOrEqual(placeholder, 200, "the placeholder reserves a README's height")
        XCTAssertLessThanOrEqual(readme, PluginOverviewSkeleton.minimumHeight, "the fixture README fits")
        XCTAssertEqual(loadedSlot, placeholder, accuracy: 1, "Details does not move when the README lands")
    }

    private func writeReport(placeholder: CGFloat, readme: CGFloat, loadedSlot: CGFloat) {
        guard let directory = ProcessInfo.processInfo.environment["HARNESS_OUT"],
            !directory.isEmpty
        else { return }
        let base = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let delta = abs(loadedSlot - placeholder)
        let markdown = """
            # Plugin overview slot

            Measured at \(Int(width)) pt wide with a short README fixture.

            | state | height (pt) |
            |---|---|
            | placeholder skeleton | \(placeholder) |
            | loaded README | \(readme) |
            | loaded slot (floored at minimum) | \(loadedSlot) |

            Details delta: \(delta) pt
            """
        try? markdown.write(
            to: base.appending(path: "report.md"), atomically: true, encoding: .utf8)
        let json = """
            {"width": \(width), "placeholder": \(placeholder), "readme": \(readme), "loadedSlot": \(loadedSlot), "detailsDelta": \(delta)}
            """
        try? json.write(
            to: base.appending(path: "report.json"), atomically: true, encoding: .utf8)
    }
}
#endif
