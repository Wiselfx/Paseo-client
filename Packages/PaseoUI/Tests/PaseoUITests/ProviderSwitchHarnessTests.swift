import PaseoProtocol
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// A small simulator harness for the provider switch marker and staging banner (upstream
/// 5f453a2f74). It hosts the production views in a 393 pt window, measures the collapsed and
/// expanded marker and the staging banner, and writes `report.md` / `report.json` to
/// `HARNESS_OUT` (the workflow sets `TEST_RUNNER_HARNESS_OUT`). It never fails on a layout
/// regression: the numbers are the result, and it fails only when the harness itself breaks.
@MainActor
final class ProviderSwitchHarnessTests: XCTestCase {
    private static let screen = CGSize(width: 393, height: 852)
    private static let contentWidth: CGFloat = 343

    private struct Measurement: Codable {
        let name: String
        let height: CGFloat
    }

    private let item = TimelineItem.ProviderSwitch(
        fromProvider: "claude", toProvider: "codex",
        fromModel: "claude-opus-4", toModel: "gpt-5",
        context: TimelineItem.ProviderSwitch.Context(
            includedItems: 42, truncated: true, charCount: 12345, budgetChars: 20000,
            omittedReasons: ["tail_window_limit", "char_budget"]))

    func testMarkerAndStagingLayout() throws {
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("provider-switch-harness")
        try FileManager.default.createDirectory(atPath: outDirectory, withIntermediateDirectories: true)

        let measurements = [
            Measurement(
                name: "marker-collapsed",
                height: height(of: ProviderSwitchMarker(item: item))),
            Measurement(
                name: "marker-expanded",
                height: height(of: ProviderSwitchMarker(item: item, initiallyExpanded: true))),
            Measurement(
                name: "staging-idle",
                height: height(
                    of: ProviderSwitchStaging(
                        providerLabel: "Codex", isRunning: false, onCancel: {}))),
            Measurement(
                name: "staging-running",
                height: height(
                    of: ProviderSwitchStaging(
                        providerLabel: "Codex", isRunning: true, onCancel: {}))),
        ]

        for measurement in measurements {
            XCTAssertGreaterThan(measurement.height, 0, "\(measurement.name) has no height")
        }
        let collapsed = try XCTUnwrap(measurements.first { $0.name == "marker-collapsed" })
        let expanded = try XCTUnwrap(measurements.first { $0.name == "marker-expanded" })
        XCTAssertGreaterThanOrEqual(
            expanded.height, collapsed.height,
            "the expanded card must not shrink the marker")

        let title = ProviderSwitchMarker.title(from: item.fromProvider, to: item.toProvider)
        let context = try XCTUnwrap(item.context)
        let lines = [
            "# Provider switch marker harness",
            "",
            "Window \(Int(Self.screen.width))x\(Int(Self.screen.height)), content width \(Int(Self.contentWidth)) pt.",
            "Title: \(title)",
            "Endpoint: \(ProviderSwitchMarker.endpointLine(item))",
            "Context: \(ProviderSwitchMarker.contextLine(context))",
            "Trimmed: \(ProviderSwitchMarker.trimmedLine(context) ?? "-")",
            "",
            "| view | height (pt) |",
            "| --- | --- |",
        ] + measurements.map {
            "| \($0.name) | \(Double($0.height).formatted(.number.precision(.fractionLength(1)))) |"
        }

        let markdown = lines.joined(separator: "\n") + "\n"
        let json = try JSONEncoder().encode(measurements)
        try markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report.md"),
            atomically: true, encoding: .utf8)
        try json.write(
            to: URL(fileURLWithPath: (outDirectory as NSString).appendingPathComponent("report.json")))
        print(markdown)
    }

    // MARK: Hosting

    private func height(of view: some View) -> CGFloat {
        let host = UIHostingController(rootView: AnyView(view.frame(width: Self.contentWidth)))
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: Self.screen))
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = CGRect(origin: .zero, size: Self.screen)
        host.view.layoutIfNeeded()
        let size = host.sizeThatFits(
            in: CGSize(width: Self.contentWidth, height: .greatestFiniteMagnitude))
        window.isHidden = true
        return size.height
    }
}
