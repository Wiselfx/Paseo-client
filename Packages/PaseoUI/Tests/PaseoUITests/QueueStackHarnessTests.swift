import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// A measurement, not a pass/fail test: hosts the production `ComposerQueueStack` with a long
/// host-owned queue and checks that the rows scroll inside the compact height cap instead of
/// pushing the input off screen. Fails only when the harness itself cannot run.
@MainActor
final class QueueStackHarnessTests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    func testLongHostQueueKeepsTheComposerSlotCapped() async throws {
        let outDirectory = try outputDirectory()
        let page = try SyntheticHistory.page(turns: 1)

        let items = (1...12).map { index in
            AgentQueueVersionedItem(
                seq: index,
                value: QueuedAgentMessage(
                    id: "q\(index)", seq: index,
                    enqueuedAt: "2026-11-30T08:00:0\(index % 10).000Z",
                    text: "Queued message \(index) with enough text to wrap onto a second line",
                    sender: index == 1
                        ? .user
                        : .agentNotification(
                            agentId: "worker-\(index)", serverId: nil,
                            title: "A worker with a deliberately long name number \(index)",
                            event: "finished"),
                    held: false, state: .queued))
        }
        let queue = AgentQueueSyncRequest.Response(
            requestId: "sync", subscriptionId: "sub-1",
            sync: AgentQueueSyncMeta(mode: "snapshot", epoch: "e1", headSeq: 12),
            snapshot: AgentQueueSnapshot(items: items, meta: AgentQueueMeta(held: true)),
            error: nil)
        let client = SyntheticDaemonClient(page: page, agentQueue: queue)
        let session = HostSession(client: client)
        let info = try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(#"{"serverId":"host","features":{"agentMessageQueue":true}}"#.utf8))
        session.agentQueue.serverInfoChanged(info)
        let store = session.conversation(for: SyntheticHistory.agentId)

        var waited = 0
        while session.agentQueue.queue(for: SyntheticHistory.agentId).items.count != 12,
            waited < 500
        {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        let loaded = session.agentQueue.queue(for: SyntheticHistory.agentId)
        guard loaded.items.count == 12 else {
            throw HarnessError(description: "the host queue never hydrated: \(loaded.status)")
        }

        let controller = ChatController(session: session, store: store)
        let host = UIHostingController(
            rootView: ComposerQueueStack(
                controller: controller, focused: .constant(true), sendBehavior: .steer))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.traitOverrides.horizontalSizeClass = .compact
        host.traitOverrides.horizontalSizeClass = .compact
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.view.layoutIfNeeded()

        let scrollViews = Self.scrollViews(in: host.view)
        guard let rowsScroll = scrollViews.max(by: { $0.bounds.height < $1.bounds.height }) else {
            throw HarnessError(description: "the queue's ScrollView was not laid out")
        }
        let compactCap = QueueHeightCap.compact
        let measured = Double(rowsScroll.bounds.height)
        let totalHeight = Double(host.sizeThatFits(in: CGSize(width: 393, height: 2000)).height)

        let report = """
            # Queue stack harness

            The production `ComposerQueueStack` hosted at 393x852 with a 12-row host queue and the
            compact horizontal size class.

            - Queue rows hydrated: \(loaded.items.count)
            - Held banner: \(loaded.held)
            - ScrollView height: \(String(format: "%.1f", measured)) pt (cap \(String(format: "%.1f", compactCap)) pt)
            - Whole track height: \(String(format: "%.1f", totalHeight)) pt

            The rows must scroll inside the cap rather than growing the composer slot.
            """
        try report.write(
            to: outDirectory.appendingPathComponent("report.md"), atomically: true,
            encoding: .utf8)

        XCTAssertLessThanOrEqual(
            measured, Double(compactCap) + 1,
            "the queue must scroll inside the compact cap, not grow past it")
        XCTAssertGreaterThan(measured, 100, "the queue collapsed instead of showing rows")
        XCTAssertLessThanOrEqual(
            totalHeight, Double(compactCap) + 16,
            "the track's padding must not push the composer past the cap")
    }

    private func outputDirectory() throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        let path =
            environment["HARNESS_OUT"] ?? environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("queue-harness")
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return URL(fileURLWithPath: path)
    }

    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        if let scroll = view as? UIScrollView { found.append(scroll) }
        for child in view.subviews {
            found.append(contentsOf: scrollViews(in: child))
        }
        return found
    }
}
