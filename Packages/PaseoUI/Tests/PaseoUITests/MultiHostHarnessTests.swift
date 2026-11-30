import Foundation
import Observation
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// The connected-shell branch of `RootView`, keyed with the same production modifier
/// (`hostSessionIdentity`): a switch replaces the session under one `.connected` case, so the
/// shell must be identified by that session. The harness drives this model from A to B and
/// checks the shell follows.
@MainActor @Observable
private final class MultiHostShellSwitchModel {
    var session: HostSession

    init(session: HostSession) {
        self.session = session
    }
}

private struct MultiHostSwitchHarnessShell: View {
    let model: MultiHostShellSwitchModel

    var body: some View {
        // The app's own connected-shell composition: shell + attention delivery + session
        // identity. If the production keying is removed, this harness's switch test fails.
        HostShellView(session: model.session, onDisconnect: {})
    }
}

/// SA47 measurement and regression harness: builds real `HostFleet`s over synthetic daemons,
/// aggregates their agents, hosts the production `SidebarAllHostsAgents` and `PaseoShellView`, and
/// checks that a switch follows the new host (conversation and presence), that an All-hosts row
/// routes to its own host, and that one host renders no All-hosts section. It writes report.md and
/// report.json to HARNESS_OUT.
@MainActor
final class MultiHostHarnessTests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    private struct Fixture {
        let fleet: HostFleet
        let clientA: SyntheticAgentsClient
        let clientB: SyntheticAgentsClient
        let sessionA: HostSession
        let sessionB: HostSession
        let hostA: UUID
        let hostB: UUID
    }

    private static let hostCount = 2
    private static let agentsPerHost = 50
    private static let aggregationRuns = 200
    private static let width: CGFloat = 393

    func testAggregateTwoHostsAndRenderAllHostsSection() async throws {
        let outDirectory = outputDirectory()
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        let fixture = try await makeFleet()
        let agents = fixture.fleet.aggregatedAgents
        step("fleet: \(agents.count) agents, serverInfo \(fixture.sessionA.serverInfo?.serverId ?? "nil")/\(fixture.sessionB.serverInfo?.serverId ?? "nil")")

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
        for _ in 0..<Self.aggregationRuns { _ = fixture.fleet.aggregatedAgents }
        let elapsed = start.duration(to: .now)
        let seconds =
            Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1e18
        let meanMicros = seconds / Double(Self.aggregationRuns) * 1_000_000

        // 2. The real sidebar section, laid out in a phone-sized window. SwiftUI's accessibility
        //    tree is not built in a unit-test host, so a row probe stands in for identifiers; the
        //    probe also hands back each row's own action, which the tap scenario invokes.
        var probeRows: [SidebarAllHostsProbe.Row] = []
        SidebarAllHostsProbe.renderedRows = { probeRows = $0 }
        defer { SidebarAllHostsProbe.renderedRows = nil }

        var tapped: (hostID: UUID, agentID: String)?
        let switchContext = HostSwitchContext()
        switchContext.openAgent = { hostID, agentID in tapped = (hostID, agentID) }
        let view = AnyView(
            SidebarAllHostsAgents()
                .padding(.horizontal, 20)
                .frame(width: Self.width, alignment: .leading)
                .background(Palette.background)
                .environment(\.hostFleet, fixture.fleet)
                .environment(\.hostSwitch, switchContext))
        let controller = UIHostingController(rootView: view)
        // A frame-only window does not give SwiftUI a scene to render into on current runtimes;
        // the transcript harness uses a connected scene when the test host has one.
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first
        {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: Self.width, height: 852))
        }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        guard
            await eventually(
                { probeRows.count == Self.hostCount * Self.agentsPerHost },
                timeout: .seconds(5))
        else {
            throw HarnessError(
                description: "the All-hosts section emitted \(probeRows.count) rows, expected "
                    + "\(Self.hostCount * Self.agentsPerHost)")
        }
        step("sidebar: \(probeRows.count) rows")
        let fitting = controller.view.sizeThatFits(
            CGSize(width: Self.width, height: .greatestFiniteMagnitude))
        let renderedRows = probeRows.count
        let renderedLabels = Set(probeRows.map(\.hostLabel)).sorted()

        // Tap a row from host B: the row's own action must route to B's host and agent.
        guard let rowB = probeRows.first(where: { $0.hostID == fixture.hostB }) else {
            throw HarnessError(description: "no All-hosts row for host B")
        }
        rowB.open()
        guard let routed = tapped, routed.hostID == fixture.hostB,
            routed.agentID.hasPrefix("b-")
        else {
            throw HarnessError(
                description: "host B's row routed to \(String(describing: tapped))")
        }
        step("tap: \(routed.agentID)")

        // 3. Single host: the All-hosts section must not render at all.
        var singleRows: [SidebarAllHostsProbe.Row] = []
        SidebarAllHostsProbe.renderedRows = { singleRows = $0 }
        let singleFleet = HostFleet()
        singleFleet.attach(
            fixture.sessionA, id: fixture.hostA, label: "Studio", serverID: "srv-a",
            asPrimary: true)
        let singleView = AnyView(
            SidebarAllHostsAgents()
                .padding(.horizontal, 20)
                .frame(width: Self.width, alignment: .leading)
                .environment(\.hostFleet, singleFleet))
        let singleController = UIHostingController(rootView: singleView)
        window.rootViewController = singleController
        singleController.view.frame = window.bounds
        singleController.view.layoutIfNeeded()
        singleController.view.setNeedsLayout()
        singleController.view.layoutIfNeeded()
        window.layoutIfNeeded()
        let singleFitting = singleController.view.sizeThatFits(
            CGSize(width: Self.width, height: .greatestFiniteMagnitude))
        step("single: \(singleRows.count) rows, \(singleFitting.height) pt")
        // The hosting controller keeps a non-zero intrinsic height of its own even for an empty
        // root, so the section's absence is the probe emitting nothing while the same setup
        // emitted every row for two hosts. The height is reported as context, not asserted.
        guard singleRows.isEmpty else {
            throw HarnessError(
                description:
                    "one host rendered an All-hosts section (\(singleRows.count) rows)")
        }

        // 3b. One attached session plus a host whose background connect failed: the section
        //     shows the failed host's status row and lays it out, and never shows an agent row
        //     for the host that has no session.
        var failedRows: [SidebarAllHostsProbe.FailedRow] = []
        var failedAgentRows: [SidebarAllHostsProbe.Row] = []
        SidebarAllHostsProbe.renderedRows = { failedAgentRows = $0 }
        SidebarAllHostsProbe.renderedFailedRows = { failedRows = $0 }
        defer { SidebarAllHostsProbe.renderedFailedRows = nil }
        let failedFleet = HostFleet()
        failedFleet.attach(
            fixture.sessionA, id: fixture.hostA, label: "Studio", serverID: "srv-a",
            asPrimary: true)
        let failedID = UUID()
        failedFleet.reportConnectionError("Offline.", for: failedID, label: "Offline box")
        let failedView = AnyView(
            SidebarAllHostsAgents()
                .padding(.horizontal, 20)
                .frame(width: Self.width, alignment: .leading)
                .background(Palette.background)
                .environment(\.hostFleet, failedFleet))
        let failedController = UIHostingController(rootView: failedView)
        window.rootViewController = failedController
        failedController.view.frame = window.bounds
        failedController.view.layoutIfNeeded()
        window.layoutIfNeeded()
        guard
            await eventually(
                { failedAgentRows.isEmpty && failedRows.count == 1 }, timeout: .seconds(5))
        else {
            throw HarnessError(
                description: "failed host: \(failedAgentRows.count) agent rows, "
                    + "\(failedRows.count) status rows (expected 0 and 1)")
        }
        guard failedRows[0].hostID == failedID, failedRows[0].label == "Offline box",
            failedRows[0].message == "Offline."
        else {
            throw HarnessError(
                description: "failed host row is \(String(describing: failedRows[0]))")
        }
        let failedFitting = failedController.view.sizeThatFits(
            CGSize(width: Self.width, height: .greatestFiniteMagnitude))
        // The single-host section rendered nothing; the failed section must add real height for
        // its header and status row.
        guard failedFitting.height > singleFitting.height else {
            throw HarnessError(
                description: "the failed host row was not laid out "
                    + "(\(failedFitting.height) vs empty \(singleFitting.height) pt)")
        }
        step(
            "failed host: \(failedAgentRows.count) agent rows, \(failedRows.count) status row "
                + "at \(failedFitting.height) pt")

        // 4. Switch primary A -> B in the real shell: the conversation and presence must follow B.
        guard fixture.sessionA.serverInfo?.serverId == "srv-a",
            fixture.sessionB.serverInfo?.serverId == "srv-b"
        else {
            throw HarnessError(description: "the synthetic sessions never received server info")
        }
        DraftStore.shared.remember(LastScreen(hostId: "harness-none"))
        let shellModel = MultiHostShellSwitchModel(session: fixture.sessionA)
        let shell = UIHostingController(rootView: MultiHostSwitchHarnessShell(model: shellModel))
        window.rootViewController = shell
        shell.view.frame = window.bounds
        shell.view.layoutIfNeeded()
        window.layoutIfNeeded()

        guard await eventually({ fixture.sessionA.hostSettings.isPresenting }, timeout: .seconds(5))
        else {
            throw HarnessError(description: "presence never started for host A")
        }
        step("shell A: presence started")
        guard
            await eventually(
                { fixture.clientA.requestedAgentIDs.contains { $0.hasPrefix("a-") } },
                timeout: .seconds(5))
        else {
            throw HarnessError(description: "the shell never opened a conversation on host A")
        }
        let aRequestsBefore = fixture.clientA.requestedAgentIDs.count
        step("shell A: conversation \(fixture.clientA.requestedAgentIDs.first ?? "none")")

        shellModel.session = fixture.sessionB
        shell.view.setNeedsLayout()
        shell.view.layoutIfNeeded()
        window.layoutIfNeeded()

        guard
            await eventually(
                {
                    fixture.sessionB.hostSettings.isPresenting
                        && !fixture.sessionA.hostSettings.isPresenting
                }, timeout: .seconds(5))
        else {
            throw HarnessError(
                description: "presence did not move from host A to host B "
                    + "(A: \(fixture.sessionA.hostSettings.isPresenting), "
                    + "B: \(fixture.sessionB.hostSettings.isPresenting))")
        }
        guard
            await eventually(
                { fixture.clientB.requestedAgentIDs.contains { $0.hasPrefix("b-") } },
                timeout: .seconds(5))
        else {
            throw HarnessError(description: "the shell never opened a conversation on host B")
        }
        guard let lastScreen = DraftStore.shared.lastScreen,
            lastScreen.hostId == "srv-b", lastScreen.agentId?.hasPrefix("b-") == true
        else {
            throw HarnessError(
                description: "the shell's screen belongs to \(String(describing: DraftStore.shared.lastScreen))")
        }
        step(
            "switch: B \(fixture.clientB.requestedAgentIDs.first ?? "none"), "
                + "screen \(lastScreen.hostId ?? "nil")/\(lastScreen.agentId ?? "nil")")
        guard fixture.clientA.requestedAgentIDs.count == aRequestsBefore else {
            throw HarnessError(
                description: "the old host's conversation was still requested after the switch")
        }
        // Captured before the reconnect below, which legitimately reloads A's conversation.
        let aRequestsAfterSwitch = fixture.clientA.requestedAgentIDs.count

        // 5. Reconnect is per host: host A resyncs its directory; host B is untouched.
        let fetchesABefore = fixture.clientA.agentFetchCount
        let fetchesBBefore = fixture.clientB.agentFetchCount
        let reconnecting = ConnectionState.reconnecting(attempt: 1, lastError: .timeout)
        fixture.clientA.push(reconnecting)
        guard await eventually({ fixture.sessionA.connection == reconnecting }) else {
            throw HarnessError(description: "host A never entered .reconnecting")
        }
        fixture.clientA.push(.connected(try SyntheticAgents.serverInfo(serverID: "srv-a")))
        guard await eventually({ fixture.clientA.agentFetchCount > fetchesABefore }) else {
            throw HarnessError(description: "host A never resynced after reconnect")
        }
        let fetchesAAfter = fixture.clientA.agentFetchCount
        let fetchesBAfter = fixture.clientB.agentFetchCount
        guard fixture.fleet.aggregatedAgents.count == Self.hostCount * Self.agentsPerHost else {
            throw HarnessError(description: "a host's agents disappeared after the other reconnected")
        }

        // 6. Report.
        let bAgentID = fixture.clientB.requestedAgentIDs.first { $0.hasPrefix("b-") } ?? ""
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
                "renderedRowCount": renderedRows,
                "renderedHostLabels": renderedLabels,
            ],
            [
                "name": "tap",
                "emittedRows": probeRows.count,
                "tappedHost": tapped?.hostID.uuidString ?? "",
                "tappedAgent": tapped?.agentID ?? "",
                "tappedHostIsB": tapped?.hostID == fixture.hostB,
            ],
            [
                "name": "singleHost",
                "renderedRowCount": singleRows.count,
                "fittingHeight": Double(singleFitting.height),
                "sectionHidden": singleRows.isEmpty,
            ],
            [
                "name": "failedHost",
                "agentRowCount": failedAgentRows.count,
                "statusRowCount": failedRows.count,
                "statusRowLabel": failedRows.first?.label ?? "",
                "statusRowMessage": failedRows.first?.message ?? "",
                "fittingHeight": Double(failedFitting.height),
            ],
            [
                "name": "switch",
                "presenceStartedB": fixture.sessionB.hostSettings.isPresenting,
                "presenceStoppedA": !fixture.sessionA.hostSettings.isPresenting,
                "hostARequestsBefore": aRequestsBefore,
                "hostARequestsAfterSwitch": aRequestsAfterSwitch,
                "hostBConversation": bAgentID,
                "lastScreenHost": lastScreen.hostId ?? "",
                "lastScreenAgent": lastScreen.agentId ?? "",
            ],
            [
                "name": "reconnect",
                "hostAFetchesBefore": fetchesABefore,
                "hostAFetchesAfter": fetchesAAfter,
                "hostBFetchesBefore": fetchesBBefore,
                "hostBFetchesAfter": fetchesBAfter,
                "hostAConversationRequestsAfterReconnect": fixture.clientA.requestedAgentIDs.count,
                "isolated": fetchesBAfter == fetchesBBefore,
            ],
        ]
        let data = try JSONSerialization.data(
            withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: outDirectory).appendingPathComponent("report.json"))

        let markdown = """
            # Multi-host harness report

            Synthetic simulators are not daemons: this measures the fleet projection, the
            All-hosts sidebar section and the shell's host switch, not network reconnect.

            ## Aggregation
            - hosts: \(Self.hostCount), agents: \(agents.count) (\(runningCount) running)
            - running-first: \(firstNonRunning) running rows lead the list
            - \(Self.aggregationRuns) passes over \(agents.count) rows: mean \(meanMicros.formatted(.number.precision(.fractionLength(1)))) us/pass

            ## Sidebar All-hosts section
            - fitting height: \(Double(fitting.height).formatted(.number.precision(.fractionLength(1)))) pt
            - rows emitted by the section: \(renderedRows)
            - host labels in the rows: \(renderedLabels.formatted())

            ## All-hosts tap
            - tapped host B row: \(tapped?.agentID.hasPrefix("b-") == true ? "yes" : "no")
            - routed agent: \(tapped?.agentID ?? "none")

            ## Single host
            - rows emitted: \(singleRows.count)
            - fitting height: \(Double(singleFitting.height).formatted(.number.precision(.fractionLength(1)))) pt

            ## Failed background host
            - agent rows: \(failedAgentRows.count)
            - status rows: \(failedRows.count) (\(failedRows.first?.label ?? "none"), \(failedRows.first?.message ?? "none"))
            - fitting height: \(Double(failedFitting.height).formatted(.number.precision(.fractionLength(1)))) pt

            ## Shell switch A -> B
            - presence on B started: \(fixture.sessionB.hostSettings.isPresenting)
            - presence on A stopped: \(!fixture.sessionA.hostSettings.isPresenting)
            - host A conversation requests across the switch: \(aRequestsBefore) -> \(aRequestsAfterSwitch)
            - host B conversation: \(bAgentID)
            - remembered screen: \(lastScreen.hostId ?? "") / \(lastScreen.agentId ?? "")

            ## Reconnect
            - host A agent fetches: \(fetchesABefore) -> \(fetchesAAfter)
            - host B agent fetches: \(fetchesBBefore) -> \(fetchesBAfter)
            - host B untouched: \(fetchesBAfter == fetchesBBefore)
            - host A conversation requests by the end (after its reconnect): \(fixture.clientA.requestedAgentIDs.count)
            """
        try markdown.write(
            to: URL(fileURLWithPath: outDirectory).appendingPathComponent("report.md"),
            atomically: true, encoding: .utf8)
    }

    // MARK: Fixtures

    private func makeFleet() async throws -> Fixture {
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
        // The shell records the host of the screen it remembers; give the sessions their daemon
        // ids the way the connection's event loop does.
        clientA.push(.connected(try SyntheticAgents.serverInfo(serverID: "srv-a")))
        clientB.push(.connected(try SyntheticAgents.serverInfo(serverID: "srv-b")))
        _ = await eventually({
            sessionA.serverInfo?.serverId == "srv-a" && sessionB.serverInfo?.serverId == "srv-b"
        })
        let hostA = UUID()
        let hostB = UUID()
        let fleet = HostFleet()
        fleet.attach(sessionA, id: hostA, label: "Studio", serverID: "srv-a", asPrimary: true)
        fleet.attach(sessionB, id: hostB, label: "Build box", serverID: "srv-b", asPrimary: false)
        return Fixture(
            fleet: fleet, clientA: clientA, clientB: clientB, sessionA: sessionA, sessionB: sessionB,
            hostA: hostA, hostB: hostB)
    }

    /// A line in the CI log before each stage, so a failure whose real error XCTest replaces
    /// with a frameworks-private gesture error still says where the harness stopped.
    private func step(_ message: String) {
        print("SA47HARNESS: \(message)")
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
}
