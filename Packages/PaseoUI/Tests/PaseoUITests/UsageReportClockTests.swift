import Foundation
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// The usage card's minute clock (upstream `useRelativeTimeTick`, 5adfd4961c). The real card body
/// is drawn at two injected clock values; the retry countdown must differ between them, not stay
/// frozen at whatever time the view first appeared.
@MainActor
final class UsageReportClockTests: XCTestCase {
    private struct RenderFailure: Error, CustomStringConvertible {
        let description: String
    }

    private static let start = ISO8601DateFormatter().date(
        from: "2026-12-01T00:00:00Z") ?? Date(timeIntervalSince1970: 0)

    private static func report() -> UsageReportEntry {
        UsageReportEntry(
            id: "claude:account",
            fetchedAt: "2026-12-01T00:00:00.000Z",
            sourceId: "claude",
            sourceLabel: "Claude",
            refresh: .automatic,
            report: .failure(
                error: "Rate limited by Claude.",
                retryAt: "2026-12-01T00:14:30.000Z"))
    }

    /// A failure whose retry time is a real offset from now, so the drawn countdown is not in the
    /// past (the TimelineView reads the real clock).
    private static func report(retryAfter seconds: TimeInterval) -> UsageReportEntry {
        let now = Date.now
        let iso = ISO8601DateFormatter()
        return UsageReportEntry(
            id: "claude:account",
            fetchedAt: iso.string(from: now),
            sourceId: "claude",
            sourceLabel: "Claude",
            refresh: .automatic,
            report: .failure(
                error: "Rate limited by Claude.",
                retryAt: iso.string(from: now.addingTimeInterval(seconds))))
    }

    func testTheRetryCountdownFollowsTheInjectedClock() throws {
        let report = Self.report()
        let early = Self.start
        let later = early.addingTimeInterval(5 * 60)

        // The same sentences the card draws (its body resolves the report at `now`).
        XCTAssertEqual(
            UsageModel.resolve(report, now: early).messages,
            ["Rate limited by Claude. Retrying in 14m"])
        XCTAssertEqual(
            UsageModel.resolve(report, now: later).messages,
            ["Rate limited by Claude. Retrying in 9m"])

        let first = try Self.render(Self.card(report: report, now: early))
        let second = try Self.render(Self.card(report: report, now: later))
        XCTAssertNotEqual(
            first, second,
            "the card's drawn pixels did not change when the clock moved five minutes")

        try Self.writeReport(
            early: UsageModel.resolve(report, now: early).messages.joined(separator: " / "),
            later: UsageModel.resolve(report, now: later).messages.joined(separator: " / "),
            firstBytes: first.count, secondBytes: second.count)
    }

    /// Draws the real `UsageReportCard`, whose only route to `UsageReportCardBody` is its
    /// `TimelineView`. Two retry times far enough apart must draw different countdowns, so the
    /// timeline is feeding its clock to the body (and the card is not drawing one frozen reading).
    func testTheCardTimelineFeedsItsClockToTheBody() throws {
        let first = try Self.render(Self.timelineCard(report: Self.report(retryAfter: 20 * 60)))
        let second = try Self.render(Self.timelineCard(report: Self.report(retryAfter: 5 * 60)))
        XCTAssertNotEqual(
            first, second,
            "the card's TimelineView drew the same countdown for two retry times")
    }

    /// The harness workflow requires the run to leave something in `HARNESS_OUT`.
    private static func writeReport(
        early: String, later: String, firstBytes: Int, secondBytes: Int
    ) throws {
        let markdown = """
            # Usage retry countdown clock

            Real `UsageReportCardBody` rendered at two injected dates; the retry sentence and the
            drawn pixels must both change.

            | clock | message | PNG bytes |
            |---|---|---|
            | t + 0 | \(early) | \(firstBytes) |
            | t + 5m | \(later) | \(secondBytes) |

            """
        let directory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("usage-clock-harness")
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true)
        try markdown.write(
            toFile: (directory as NSString).appendingPathComponent("report.md"),
            atomically: true, encoding: .utf8)
    }

    private static func card(report: UsageReportEntry, now: Date) -> some View {
        UsageReportCardBody(
            report: report,
            displayAs: .used,
            pinnedWindowIds: [],
            pinnable: false,
            onTogglePin: { _ in },
            onRefresh: nil,
            now: now)
    }

    /// The production card, TimelineView included.
    private static func timelineCard(report: UsageReportEntry) -> some View {
        UsageReportCard(
            report: report,
            displayAs: .used,
            pinnedWindowIds: [],
            pinnable: false,
            onTogglePin: { _ in })
    }

    private static func render(_ view: some View) throws -> Data {
        let renderer = ImageRenderer(content: view.frame(width: 340))
        renderer.scale = 2
        guard let image = renderer.uiImage, let data = image.pngData() else {
            throw RenderFailure(description: "ImageRenderer produced no image")
        }
        return data
    }
}
