import Foundation
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// SA47 measurement, not a pass/fail test: it builds a real `HostFleet` over two synthetic
/// daemons, aggregates their agents, hosts the production `SidebarAllHostsAgents`, and checks
/// that one host's reconnect does not refetch the other's directory. It writes report.md and
/// report.json to HARNESS_OUT and fails only when the harness itself cannot run.
@MainActor
final class MultiHostHarnessTests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    private static let hostCount = 2
    private static let agentsPerHost = 50
    private static let aggregationRuns = 200
    private static let width: CGFloat = 393

    func testAggregateTwoHostsAndRenderAllHostsSection() async throws {
        let outDirectory = outputDirectory()
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        let (fleet, clientA, clientB, sessionA, sessionB) = try await makeFleet()
        let agents = fleet.aggregatedAgents

        // 1. Aggregation: order and cost over both hosts.
        guard agents.count == Self.hostCount * Self.agentsPerHost else {
            throw HarnessError(
                description:
                    "expected \(Self.hostCount * Self.agentsPerHost) rows, got \(agents.count)")
        }
        let runningCount = agents.filter { $0.agent.status == .running }.count
        let firstNonRunning = agents.firstIndex { $0.agent.status != .running } ?? agents.count
        guard !agents.dropFirst(firstNonRunning).contains(where: { $0.agent.status == .running })
        else {
            throw HarnessError(description: "a running agent sorted after an idle one")
        }

        let clock = ContinuousClock()
        let start = clock.now
        for _ in 0..<Self.aggregationRuns { _ = fleet.aggregatedAgents }
        let elapsed = start.duration(to: .now)
        let seconds =
            Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1e18
        let meanMicros = seconds / Double(Self.aggregationRuns) * 1_000_000

        // 2. The real sidebar section, laid out in a phone-sized window.
        let switchContext = HostSwitchContext()
        let view = AnyView(
            SidebarAllHostsAgents()
                .padding(.horizontal, 20)
                .frame(width: Self.width, alignment: .leading)
                .background(Palette.background)
                .environment(\.hostFleet, fleet)
                .environment(\.hostSwitch, switchContext))
        let controller = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: Self.width, height: 852))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        let fitting = controller.view.sizeThatFits(
            CGSize(width: Self.width, height: .greatestFiniteMagnitude))
        let rowIdentifiers = accessibilityIdentifiers(in: controller.view)
        let imageHeight = ImageRenderer(content: view).uiImage?.size.height ?? 0

        // 3. Reconnect is per host: host A resyncs its directory; host B is untouched.
        let fetchesABefore = clientA.agentFetchCount
        let fetchesBBefore = clientB.agentFetchCount
        let reconnecting = ConnectionState.reconnecting(attempt: 1, lastError: .timeout)
        clientA.push(reconnecting)
        guard await eventually({ sessionA.connection == reconnecting }) else {
            throw HarnessError(description: "host A never entered .reconnecting")
        }
        clientA.push(.connected(try SyntheticAgents.serverInfo(serverID: "srv-a")))
        guard await eventually({ clientA.agentFetchCount > fetchesABefore }) else {
            throw HarnessError(description: "host A never resynced after reconnect")
        }
        let fetchesAAfter = clientA.agentFetchCount
        let fetchesBAfter = clientB.agentFetchCount
        guard fleet.aggregatedAgents.count == Self.hostCount * Self.agentsPerHost else {
            throw HarnessError(description: "a host's agents disappeared after the other reconnected")
        }
        _ = sessionB

        // 4. Report.
        let rows: [[String: Any]] = [
            [
                "name": "aggregation",
                "hosts": Self.hostCount,
                "agents": agents.count,
                "running": runningCount,
                "runs": Self.aggregationRuns,
                "meanMicros": meanMicros,
                "firstRunningPrefix": firstNonRunning,
            ],
            [
                "name": "sidebar",
                "fittingHeight": Double(fitting.height),
                "imageHeight": Double(imageHeight),
                "rowIdentifierCount": rowIdentifiers.count,
                "rowIdentifiers": rowIdentifiers,
            ],
            [
                "name": "reconnect",
                "hostAFetchesBefore": fetchesABefore,
                "hostAFetchesAfter": fetchesAAfter,
                "hostBFetchesBefore": fetchesBBefore,
                "hostBFetchesAfter": fetchesBAfter,
                "isolated": fetchesBAfter == fetchesBBefore,
            ],
        ]
        let data = try JSONSerialization.data(
            withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: outDirectory).appendingPathComponent("report.json"))

        let markdown = """
            # Multi-host harness report

            Synthetic simulators are not daemons: this measures the fleet projection and the
            All-hosts sidebar section, not network reconnect.

            ## Aggregation
            - hosts: \(Self.hostCount), agents: \(agents.count) (\(runningCount) running)
            - running-first: \(firstNonRunning) running rows lead the list
            - \(Self.aggregationRuns) passes over \(agents.count) rows: mean \(String(format: "%.1f", meanMicros)) us/pass

            ## Sidebar All-hosts section
            - fitting height: \(String(format: "%.1f", fitting.height)) pt
            - rendered image height: \(String(format: "%.1f", imageHeight)) pt
            - rows with an accessibility id: \(rowIdentifiers.count)
            \(rowIdentifiers.prefix(5).map { "- \($0)" }.joined(separator: "\n"))

            ## Reconnect
            - host A agent fetches: \(fetchesABefore) -> \(fetchesAAfter)
            - host B agent fetches: \(fetchesBBefore) -> \(fetchesBAfter)
            - host B untouched: \(fetchesBAfter == fetchesBBefore)
            """
        try markdown.write(
            to: URL(fileURLWithPath: outDirectory).appendingPathComponent("report.md"),
            atomically: true, encoding: .utf8)
    }

    // MARK: Fixtures

    private func makeFleet() async throws
        -> (
            HostFleet, SyntheticAgentsClient, SyntheticAgentsClient, HostSession, HostSession
        )
    {
        let responseA = try SyntheticAgents.response(
            host: "a", count: Self.agentsPerHost, base: Date(timeIntervalSince1970: 1_780_000_000))
        let responseB = try SyntheticAgents.response(
            host: "b", count: Self.agentsPerHost, base: Date(timeIntervalSince1970: 1_780_000_000))
        let clientA = SyntheticAgentsClient(agents: responseA)
        let clientB = SyntheticAgentsClient(agents: responseB)
        let sessionA = HostSession(client: clientA)
        let sessionB = HostSession(client: clientB)
        await sessionA.start()
        await sessionB.start()
        let fleet = HostFleet()
        fleet.attach(
            sessionA, id: UUID(), label: "Studio", serverID: "srv-a", asPrimary: true)
        fleet.attach(sessionB, id: UUID(), label: "Build box", serverID: "srv-b", asPrimary: false)
        return (fleet, clientA, clientB, sessionA, sessionB)
    }

    private func outputDirectory() -> String {
        ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("multi-host-harness")
    }

    private func eventually(
        _ condition: @MainActor () -> Bool, timeout: Duration = .seconds(2)
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    /// The identifiers SwiftUI put in the accessibility tree, so the report can prove the rows
    /// exist rather than only that the section has a height.
    private func accessibilityIdentifiers(in root: UIView) -> [String] {
        var result: Set<String> = []
        func walk(_ view: UIView) {
            if let id = view.accessibilityIdentifier, id.hasPrefix("sidebar.allHosts") {
                result.insert(id)
            }
            let count = view.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for index in 0..<count {
                    if let element = view.accessibilityElement(at: index) as? UIAccessibilityIdentification,
                        let id = element.accessibilityIdentifier,
                        id.hasPrefix("sidebar.allHosts")
                    {
                        result.insert(id)
                    }
                }
            }
            for subview in view.subviews { walk(subview) }
        }
        walk(root)
        return result.sorted()
    }
}
