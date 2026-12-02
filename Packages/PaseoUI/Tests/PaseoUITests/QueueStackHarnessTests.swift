import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// Measurements, not pass/fail tests: hosts the production `ComposerQueueStack` with a host-owned
/// queue (and the 0.17.4 client-only queue) and checks the rows size to their content until the
/// compact height cap, where they scroll instead of pushing the input off screen. Fails only when
/// the harness itself cannot run or the composer slot regresses.
@MainActor
final class QueueStackHarnessTests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    /// The laid-out height of the production queue stack, written by `onGeometryChange` because
    /// the root hosting view always fills the window and cannot report its child's height.
    private final class HeightBox {
        var value: CGFloat = 0
    }

    /// The production queue stack in the same top-anchored column the composer uses, with an
    /// inert probe on the stack itself.
    private struct MeasuredQueueStack: View {
        let controller: ChatController
        let height: HeightBox

        var body: some View {
            VStack(spacing: 0) {
                ComposerQueueStack(
                    controller: controller, focused: .constant(true), sendBehavior: .steer)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { value in
                        height.value = value
                    }
                Spacer(minLength: 0)
            }
        }
    }

    private struct HostedQueue {
        let host: UIHostingController<MeasuredQueueStack>
        let window: UIWindow
        let controller: ChatController
        let store: ConversationStore
        let height: HeightBox
    }

    // MARK: Long host queue

    func testLongHostQueueKeepsTheComposerSlotCapped() async throws {
        let items = (1...12).map { index in
            QueuedAgentMessage(
                id: "q\(index)", seq: index,
                enqueuedAt: "2026-11-30T08:00:0\(index % 10).000Z",
                text: "Queued message \(index) with enough text to wrap onto a second line",
                sender: index == 1
                    ? .user
                    : .agentNotification(
                        agentId: "worker-\(index)", serverId: nil,
                        title: "A worker with a deliberately long name number \(index)",
                        event: "finished"),
                held: false, state: .queued)
        }
        let hosted = try await hostedHostQueue(items, held: true)

        let scrollViews = Self.scrollViews(in: hosted.host.view)
        guard let rowsScroll = scrollViews.max(by: { $0.bounds.height < $1.bounds.height }) else {
            throw HarnessError(description: "the queue's ScrollView was not laid out")
        }
        let compactCap = Double(QueueHeightCap.compact)
        let measured = Double(rowsScroll.bounds.height)
        let totalHeight = Double(hosted.height.value)

        let report = """
            # Queue stack harness — long host queue

            The production `ComposerQueueStack` hosted at 393x852 with a 12-row host queue and the
            compact horizontal size class.

            - Queue rows: 12
            - Held banner: true
            - ScrollView height: \(Self.points(measured)) pt (cap \(Self.points(compactCap)) pt)
            - Whole track height: \(Self.points(totalHeight)) pt

            The rows must scroll inside the cap rather than growing the composer slot.
            """
        try write(report, named: "report.md")

        XCTAssertLessThanOrEqual(
            measured, compactCap + 1,
            "the queue must scroll inside the compact cap, not grow past it")
        XCTAssertGreaterThan(measured, 100, "the queue collapsed instead of showing rows")
    }

    // MARK: Short host queue

    func testShortHostQueueTracksItsContent() async throws {
        let one = try await hostedHostQueue(Self.shortMessages(count: 1), held: false)
        let two = try await hostedHostQueue(Self.shortMessages(count: 2), held: false)

        let oneHeight = Double(one.height.value)
        let twoHeight = Double(two.height.value)
        let compactCap = Double(QueueHeightCap.compact)

        let report = """
            # Queue stack harness — short host queue

            A one- and a two-row host queue, hosted at 393x852 with the compact size class.

            - 1-row track height: \(Self.points(oneHeight)) pt
            - 2-row track height: \(Self.points(twoHeight)) pt
            - Compact cap: \(Self.points(compactCap)) pt
            - Scroll views: \(Self.scrollViews(in: one.host.view).count) (1 row), \
            \(Self.scrollViews(in: two.host.view).count) (2 rows)

            A short queue must take only its content height; a greedy ScrollView would reserve the
            whole cap even for one row.
            """
        try write(report, named: "report-short-host.md")

        XCTAssertGreaterThan(oneHeight, 30, "the single row vanished")
        XCTAssertLessThan(
            oneHeight, compactCap - 20,
            "one row must not reserve the compact cap (greedy ScrollView regression)")
        XCTAssertLessThan(
            twoHeight, compactCap - 10,
            "two rows must not reserve the compact cap (greedy ScrollView regression)")
        XCTAssertGreaterThan(
            twoHeight - oneHeight, 24, "the second row did not add its height")
        XCTAssertTrue(
            Self.scrollViews(in: one.host.view).isEmpty,
            "a one-row queue needs no ScrollView")
        XCTAssertTrue(
            Self.scrollViews(in: two.host.view).isEmpty,
            "a two-row queue needs no ScrollView")
    }

    // MARK: Legacy (0.17.4) queue

    func testLongLegacyQueueKeepsTheComposerSlotCapped() async throws {
        let hosted = try await hostedLegacyQueue(count: 12)

        let scrollViews = Self.scrollViews(in: hosted.host.view)
        guard let rowsScroll = scrollViews.max(by: { $0.bounds.height < $1.bounds.height }) else {
            throw HarnessError(description: "the legacy queue's ScrollView was not laid out")
        }
        let compactCap = Double(QueueHeightCap.compact)
        let measured = Double(rowsScroll.bounds.height)

        let report = """
            # Queue stack harness — long 0.17.4 queue

            The production `ComposerQueueStack` on a daemon without `agentMessageQueue`, hosted at
            393x852 with a 12-row client-only queue and the compact size class.

            - Legacy rows: 12
            - ScrollView height: \(Self.points(measured)) pt (cap \(Self.points(compactCap)) pt)

            The same cap must hold on the owner's current path.
            """
        try write(report, named: "report-legacy-long.md")

        XCTAssertLessThanOrEqual(
            measured, compactCap + 1,
            "the legacy queue must scroll inside the compact cap, not grow past it")
        XCTAssertGreaterThan(measured, 100, "the legacy queue collapsed instead of showing rows")
    }

    func testShortLegacyQueueTracksItsContent() async throws {
        let one = try await hostedLegacyQueue(count: 1)
        let two = try await hostedLegacyQueue(count: 2)

        let oneHeight = Double(one.height.value)
        let twoHeight = Double(two.height.value)
        let compactCap = Double(QueueHeightCap.compact)

        let report = """
            # Queue stack harness — short 0.17.4 queue

            A one- and a two-row client-only queue on a daemon without `agentMessageQueue`.

            - 1-row track height: \(Self.points(oneHeight)) pt
            - 2-row track height: \(Self.points(twoHeight)) pt
            - Compact cap: \(Self.points(compactCap)) pt
            - Scroll views: \(Self.scrollViews(in: one.host.view).count) (1 row), \
            \(Self.scrollViews(in: two.host.view).count) (2 rows)
            """
        try write(report, named: "report-legacy-short.md")

        XCTAssertGreaterThan(oneHeight, 30, "the single legacy row vanished")
        XCTAssertLessThan(
            oneHeight, compactCap - 20,
            "one legacy row must not reserve the compact cap")
        XCTAssertLessThan(
            twoHeight, compactCap - 10,
            "two legacy rows must not reserve the compact cap")
        XCTAssertGreaterThan(
            twoHeight - oneHeight, 24, "the second legacy row did not add its height")
        XCTAssertTrue(
            Self.scrollViews(in: one.host.view).isEmpty,
            "a one-row legacy queue needs no ScrollView")
        XCTAssertTrue(
            Self.scrollViews(in: two.host.view).isEmpty,
            "a two-row legacy queue needs no ScrollView")
    }

    // MARK: Building

    private func hostedHostQueue(
        _ messages: [QueuedAgentMessage], held: Bool
    ) async throws -> HostedQueue {
        let items = messages.map { AgentQueueVersionedItem(seq: $0.seq, value: $0) }
        let response = AgentQueueSyncRequest.Response(
            requestId: "sync", subscriptionId: "sub-1",
            sync: AgentQueueSyncMeta(
                mode: "snapshot", epoch: "e1", headSeq: messages.map(\.seq).max() ?? 0),
            snapshot: AgentQueueSnapshot(items: items, meta: AgentQueueMeta(held: held)))
        let client = SyntheticDaemonClient(
            page: try SyntheticHistory.page(turns: 1), agentQueue: response)
        let session = HostSession(client: client)
        let info = try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(#"{"serverId":"host","features":{"agentMessageQueue":true}}"#.utf8))
        session.agentQueue.serverInfoChanged(info)
        let store = session.conversation(for: SyntheticHistory.agentId)

        var waited = 0
        while session.agentQueue.queue(for: SyntheticHistory.agentId).items.count
            != messages.count, waited < 500
        {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        let loaded = session.agentQueue.queue(for: SyntheticHistory.agentId)
        guard loaded.items.count == messages.count else {
            throw HarnessError(description: "the host queue never hydrated: \(loaded.status)")
        }

        let controller = ChatController(session: session, store: store)
        return try await hosted(controller: controller, store: store)
    }

    private func hostedLegacyQueue(count: Int) async throws -> HostedQueue {
        let client = SyntheticDaemonClient(page: try SyntheticHistory.page(turns: 1))
        let session = HostSession(client: client)
        let info = try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(#"{"serverId":"host","features":{"agentMessageQueue":false}}"#.utf8))
        session.agentQueue.serverInfoChanged(info)
        let store = session.conversation(for: SyntheticHistory.agentId)
        let controller = ChatController(session: session, store: store)
        // In-memory: the harness must not touch the app's persisted queue.
        controller.composerQueue = ComposerQueueStore(fileURL: nil)
        controller.composerQueue.mutate(store.agentId) { queue in
            for index in 1...count {
                _ = queue.enqueue(Self.legacyText(index))
            }
        }
        return try await hosted(controller: controller, store: store)
    }

    private func hosted(
        controller: ChatController, store: ConversationStore
    ) async throws -> HostedQueue {
        let height = HeightBox()
        let host = UIHostingController(
            rootView: MeasuredQueueStack(controller: controller, height: height))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.traitOverrides.horizontalSizeClass = .compact
        host.traitOverrides.horizontalSizeClass = .compact
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.view.layoutIfNeeded()
        var waited = 0
        while height.value == 0, waited < 50 {
            try await Task.sleep(for: .milliseconds(10))
            host.view.layoutIfNeeded()
            waited += 1
        }
        return HostedQueue(
            host: host, window: window, controller: controller, store: store, height: height)
    }

    private static func shortMessages(count: Int) -> [QueuedAgentMessage] {
        (1...count).map { index in
            QueuedAgentMessage(
                id: "q\(index)", seq: index, enqueuedAt: "", text: "Queued \(index)",
                sender: .user, held: false, state: .queued)
        }
    }

    private static func legacyText(_ index: Int) -> String {
        "Queued message \(index) with enough text to wrap onto a second line"
    }

    private func write(_ report: String, named name: String) throws {
        let outDirectory = try outputDirectory()
        try report.write(
            to: outDirectory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func outputDirectory() throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        let path =
            environment["HARNESS_OUT"] ?? environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("queue-harness")
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return URL(fileURLWithPath: path)
    }

    private static func points(_ value: Double) -> String {
        String(format: "%.1f", value)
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
