import Darwin
import Foundation
import PaseoKit
import PaseoProtocol
import QuartzCore
import SwiftTerm
import SwiftUI
import UIKit
import XCTest

@testable import PaseoStore
@testable import PaseoUI

/// The measured performance baseline for the journeys the owner feels most. It renders production
/// views (the connected shell, `ChatScreen`, `PaseoSidebar`, the real terminal surface, the
/// composer) with deterministic daemon payloads, drives them in small steps, and writes
/// `report.md` / `report.json` to `HARNESS_OUT`.
///
/// It is a measurement, not a pass/fail budget: it fails only when the harness itself cannot get a
/// number (a view never appeared, a store never became ready). Every journey runs three times;
/// frame pacing is a `CADisplayLink`, memory is sampled `phys_footprint`.
///
/// Re-run on CI:
/// `gh workflow run transcript-harness.yml --ref <branch> -f only_testing=PaseoUITests/PerfBaselineHarnessTests`
/// then `gh run download <run-id> -n transcript-harness -D <dir>` for report.md / report.json.
@MainActor
final class PerfBaselineHarnessTests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    private static let repetitions = 3
    private static let longTurns = 400
    private static let longEntriesPerTurn = 5
    private static let switchAgentCount = 10
    private static let switchTurns = 30
    private static let sidebarAgentCount = 300
    private static let sidebarWorkspaceCount = 20
    private static let terminalFloodBytes = 2 * 1024 * 1024

    private var notes: [String] = []
    private var harnessFailures: [String] = []

    // MARK: Test

    func testPerfBaselineJourneys() async throws {
        setenv("PASEO_PERF_FORCE", "1", 1)
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("perf-baseline")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)
        if !PaseoPerf.enabled {
            harnessFailures.append(
                "PASEO_PERF_FORCE did not enable PaseoPerf; body counts and spans would be empty")
        }
        // Clear any body counts left by another harness in this process.
        _ = PerfHarness.drainBodies()
        UserDefaults.standard.removeObject(forKey: "paseo.turnHeights.v1")
        UserDefaults.standard.removeObject(forKey: "paseo.sidebar.collapsedProjects")
        UserDefaults.standard.removeObject(forKey: "paseo.sidebar.hiddenWorkspaces")
        DraftStore.shared.remember(LastScreen())

        var journeys: [PerfJourneyReport] = []
        let simulator = UIDevice.current

        /// Write whatever has been measured so far, so a later journey crashing the process still
        /// leaves the earlier numbers in the artifact.
        @MainActor func checkpoint() {
            let note =
                "Simulator \(simulator.model), iOS \(simulator.systemVersion), partial report. "
                + "PaseoPerf enabled: \(PaseoPerf.enabled)."
            try? PerfReportWriter.write(journeys, device: note, directory: outDirectory)
        }

        @MainActor func run(
            _ name: String, latencyLabel: String, notes: [String],
            _ body: (Int) async throws -> [String: Any]
        ) async {
            var runs: [[String: Any]] = []
            for repetition in 0..<Self.repetitions {
                do {
                    runs.append(try await body(repetition))
                } catch {
                    harnessFailures.append("\(name) run \(repetition + 1): \(error)")
                    break
                }
            }
            if !runs.isEmpty {
                journeys.append(
                    PerfJourneyReport(
                        name: name, notes: notes, runs: runs, latencyLabel: latencyLabel))
            }
        }

        await run(
            "Cold launch to interactive (fixture host)",
            latencyLabel: "interactiveMs",
            notes: [
                "A fresh HostSession and a fresh HostShellView; the remembered screen opens the "
                    + "conversation. This is the view-tree cold host, not process launch (dyld, "
                    + "AppModel and the unsigned-IPA launch are outside the package test host).",
                "firstFrameMs is the first presented frame after the window is made key; "
                    + "interactiveMs adds the restored conversation's store load and composer mount.",
                "ComposerWarmup.scheduleOnce() is once per process, so run 1 carries work runs 2-3 do not.",
            ]
        ) { try await self.coldLaunchRun($0) }
        checkpoint()

        await run(
            "Open a 2,000-entry conversation",
            latencyLabel: "settledMs",
            notes: [
                "\(Self.longTurns) turns x \(Self.longEntriesPerTurn) entries = "
                    + "\(Self.longTurns * Self.longEntriesPerTurn) timeline entries, including tool "
                    + "calls, code blocks, tables, lists, quotes and local-image Markdown. The tail "
                    + "page carries all of it (the client's normal tail limit is 40; this is the "
                    + "worst case the turn builder and transcript layout can meet in one open).",
                "The wire JSON is decoded inside the request, so settledMs includes it.",
                "CI cannot fetch workspace image bytes, so image blocks settle to their placeholder.",
            ]
        ) { try await self.longConversationRun($0) }
        checkpoint()

        await run(
            "Switch between 10 agents",
            latencyLabel: "switchMedianMs",
            notes: [
                "The same sequence the shell's `.id(agentId)` performs: open the conversation, "
                    + "build a fresh ChatScreen/ChatController, mount it in one window, settle. "
                    + "HostSession's retention limit (6) evicts older conversations during the pass.",
                "switchMedianMs is one switch (the 10-switch median); memoryGrowthMB is the last "
                    + "footprint minus the first, inside one 10-switch pass.",
            ]
        ) { try await self.agentSwitchRun($0) }
        checkpoint()

        await run(
            "Sidebar: 300 agents / 20 workspaces",
            latencyLabel: "firstFrameMs",
            notes: [
                "The real PaseoSidebar over a 300-agent directory across \(Self.sidebarWorkspaceCount) "
                    + "workspaces and 20 projects. A second empty host turns on the All-hosts section, "
                    + "so all 300 agents are real scrollable rows over the 20-workspace directory; live "
                    + "agent updates arrive at ~13 Hz while the list scrolls, the worst realistic "
                    + "invalidation load.",
                "firstFrameMs is the first frame after hosting; the frame table covers the scroll.",
            ]
        ) { try await self.sidebarRun($0) }
        checkpoint()

        await run(
            "Stream a long Markdown reply",
            latencyLabel: "applyP95Ms",
            notes: [
                "A running turn receives 4-character assistant deltas at a 16 ms cadence (~60 "
                    + "tokens/s), merged by the production TimelineState. applyP95Ms is the main-thread "
                    + "time of `applyTimelineDeltas` per delta; the frame table covers the whole stream.",
                "drawnMoves counts existing cells whose content-space Y moved more than 0.5 pt while "
                    + "later text streamed (the streaming cell itself is excluded). It must be 0.",
            ]
        ) { try await self.streamRun($0) }
        checkpoint()

        await run(
            "Terminal flood: 2 MB, then typing",
            latencyLabel: "inputP95Ms",
            notes: [
                "The real PaseoTerminalView against a real TerminalsStore and a scripted daemon, "
                    + "fed \(Self.terminalFloodBytes / (1024 * 1024)) MB of coloured output in ~3.5 KB "
                    + "frames at a 2 ms cadence. inputP95Ms is keystroke-to-PTY after the flood "
                    + "(TerminalInput reaching the scripted daemon); the echo path back needs a real "
                    + "daemon and is not simulated.",
            ]
        ) { try await self.terminalRun($0) }
        checkpoint()

        await run(
            "Composer typing with a long draft",
            latencyLabel: "keystrokeP95Ms",
            notes: [
                "The real ChatScreen composer with a ~4,000-character, 40-line draft. Each keystroke "
                    + "is a programmatic `UITextView.insertText` (what the keyboard calls), timed to "
                    + "the next presented frame. The test host has no hardware keyboard, so the "
                    + "keyboard-avoidance resize is not part of this number.",
            ]
        ) { try await self.composerRun($0) }
        checkpoint()

        let deviceNote =
            "Simulator \(simulator.model), iOS \(simulator.systemVersion), window "
            + "\(Int(PerfHarness.screen.width))x\(Int(PerfHarness.screen.height)), dark trait, "
            + "Debug build (transcript-harness.yml uses -configuration Debug). "
            + "\(Self.repetitions) repetitions per journey in one process. PaseoPerf enabled: "
            + "\(PaseoPerf.enabled). Notes: " + notes.joined(separator: "; ") + "."
        try PerfReportWriter.write(journeys, device: deviceNote, directory: outDirectory)

        let reportPath = (outDirectory as NSString).appendingPathComponent("report.md")
        if let markdown = try? String(contentsOfFile: reportPath, encoding: .utf8) {
            let attachment = XCTAttachment(string: markdown)
            attachment.name = "report.md"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(
            harnessFailures.isEmpty,
            "the performance harness could not measure:\n" + harnessFailures.joined(separator: "\n"))
    }

    // MARK: Journeys

    private func coldLaunchRun(_ repetition: Int) async throws -> [String: Any] {
        _ = PerfHarness.drainBodies()
        let pageData = [
            "cold-0": try PerfFixtures.timelinePageData(agentId: "cold-0", turns: 80)
        ]
        let client = try makeClient(
            host: "cold", agents: 12, workspaces: 1, pageData: pageData)
        let session = HostSession(client: client)
        DraftStore.shared.remember(LastScreen(hostId: "srv-perf", agentId: "cold-0"))

        let probe = PerfFrameProbe()
        let memory = PerfMemoryProbe()
        probe.start()
        memory.start()
        defer {
            _ = probe.stop()
            _ = memory.stop()
        }
        let startedAt = CACurrentMediaTime()
        // The launch work the app does after its first frame: connect, fetch the directory, open
        // the restored conversation. The shell is hosted at the same time, as RootView does.
        let boot = Task { @MainActor in
            await session.start()
            if let info = try? PerfFixtures.serverInfo(serverId: "srv-perf") {
                client.push(.connected(info))
            }
        }
        let (window, _) = PerfHarness.makeWindow(
            HostShellView(session: session, onDisconnect: {}))
        await boot.value
        let firstFrame = await PerfHarness.firstFrame(probe, since: startedAt)

        let interactive = await PerfHarness.waitUntil(timeout: .seconds(30)) {
            PerfHarness.find(TranscriptCollectionView.self, in: window) != nil
                && PerfHarness.find(ComposerUITextView.self, in: window) != nil
        }
        let interactiveMs = (CACurrentMediaTime() - startedAt) * 1000
        guard interactive,
            let collectionView = PerfHarness.find(TranscriptCollectionView.self, in: window),
            let engine = collectionView.engine
        else {
            PerfHarness.tearDown(window)
            throw HarnessError(description: "the shell never mounted the restored conversation")
        }
        let settled = await PerfHarness.waitUntilSettled(collectionView, engine: engine)
        let settledMs = (CACurrentMediaTime() - startedAt) * 1000
        try? await Task.sleep(for: .milliseconds(200))

        let stats = probe.stop()
        let peakMB = memory.stop()
        let bodies = PerfHarness.drainBodies()
        let requestMs = client.firstTimelineRequest("cold-0").map { ($0 - startedAt) * 1000 } ?? -1
        PerfHarness.tearDown(window)
        DraftStore.shared.remember(LastScreen())
        try? await Task.sleep(for: .milliseconds(300))

        notes.append(
            "cold run \(repetition + 1): first frame \(format(firstFrame ?? -1)) ms, interactive "
                + "\(format(interactiveMs)) ms, settled \(format(settledMs)) ms, engine items "
                + "\(engine.items.count)")
        return [
            "interactiveMs": interactiveMs,
            "firstFrameMs": firstFrame ?? -1,
            "settledMs": settledMs,
            "timelineRequestMs": requestMs,
            "agents": session.agents.count,
            "turns": 80,
            "settled": settled,
            "frames": stats.json,
            "peakMB": peakMB,
            "bodies": bodies,
        ]
    }

    private func longConversationRun(_ repetition: Int) async throws -> [String: Any] {
        _ = PerfHarness.drainBodies()
        let pageData = [
            "long-0": try PerfFixtures.timelinePageData(
                agentId: "long-0", turns: Self.longTurns,
                entriesPerTurn: Self.longEntriesPerTurn)
        ]
        let client = try makeClient(host: "long", agents: 1, workspaces: 1, pageData: pageData)
        let session = try await startSession(client)
        let probe = PerfFrameProbe()
        let memory = PerfMemoryProbe()
        probe.start()
        memory.start()
        defer {
            _ = probe.stop()
            _ = memory.stop()
        }
        let startedAt = CACurrentMediaTime()
        let store = session.conversation(for: "long-0")
        let (window, _) = PerfHarness.makeWindow(ChatScreen(session: session, store: store))
        let firstFrame = await PerfHarness.firstFrame(probe, since: startedAt)

        guard
            await PerfHarness.waitUntil(
                timeout: .seconds(60),
                {
                    store.phase == .ready && store.turns.count == Self.longTurns
                }
            )
        else {
            PerfHarness.tearDown(window)
            throw HarnessError(
                description: "the long conversation built \(store.turns.count) turns in "
                    + "\(store.phase)")
        }
        guard
            let (collectionView, engine) = await PerfHarness.waitForTranscript(
                in: window, expectedItems: store.turns.count + 1, timeout: .seconds(60))
        else {
            PerfHarness.tearDown(window)
            throw HarnessError(description: "the long conversation's transcript never appeared")
        }
        _ = await PerfHarness.waitUntilSettled(
            collectionView, engine: engine, timeout: .seconds(60))
        let settledMs = (CACurrentMediaTime() - startedAt) * 1000
        try? await Task.sleep(for: .milliseconds(200))

        let stats = probe.stop()
        let peakMB = memory.stop()
        let bodies = PerfHarness.drainBodies()
        let entries = store.timeline.rows.count
        PerfHarness.tearDown(window)
        try? await Task.sleep(for: .milliseconds(300))

        notes.append(
            "long run \(repetition + 1): \(entries) rows, \(store.turns.count) turns, first frame "
                + "\(format(firstFrame ?? -1)) ms, settled \(format(settledMs)) ms, content "
                + "\(Int(collectionView.contentSize.height)) pt")
        return [
            "settledMs": settledMs,
            "firstFrameMs": firstFrame ?? -1,
            "entries": entries,
            "turns": store.turns.count,
            "contentHeight": Double(collectionView.contentSize.height),
            "frames": stats.json,
            "peakMB": peakMB,
            "bodies": bodies,
        ]
    }

    private func agentSwitchRun(_ repetition: Int) async throws -> [String: Any] {
        _ = PerfHarness.drainBodies()
        var pageData: [String: Data] = [:]
        for index in 0..<Self.switchAgentCount {
            pageData["sw-\(index)"] = try PerfFixtures.timelinePageData(
                agentId: "sw-\(index)", turns: Self.switchTurns)
        }
        let client = try makeClient(
            host: "sw", agents: Self.switchAgentCount, workspaces: Self.switchAgentCount,
            pageData: pageData)
        let session = try await startSession(client)
        guard
            await PerfHarness.waitUntil(
                timeout: .seconds(10),
                {
                    session.agents.count == Self.switchAgentCount
                }
            )
        else { throw HarnessError(description: "the switch directory never loaded") }

        let (window, _) = PerfHarness.makeWindow(AnyView(Palette.background.ignoresSafeArea()))
        let probe = PerfFrameProbe()
        let memory = PerfMemoryProbe()
        probe.start()
        memory.start()
        defer {
            _ = probe.stop()
            _ = memory.stop()
        }
        let startedAt = CACurrentMediaTime()
        var latencies: [Double] = []
        var footprints: [Double] = []
        var bodiesTotal: [String: Int] = [:]

        for index in 0..<Self.switchAgentCount {
            let agentId = "sw-\(index)"
            let switchStartedAt = CACurrentMediaTime()
            let store = session.conversation(for: agentId)
            let host = UIHostingController(rootView: ChatScreen(session: session, store: store))
            window.rootViewController = host
            host.view.frame = window.bounds
            window.layoutIfNeeded()
            guard
                await PerfHarness.waitUntil(
                    timeout: .seconds(20),
                    {
                        store.phase == .ready && store.turns.count == Self.switchTurns
                    }
                )
            else {
                PerfHarness.tearDown(window)
                throw HarnessError(description: "\(agentId) never became ready: \(store.phase)")
            }
            guard
                let (collectionView, engine) = await PerfHarness.waitForTranscript(
                    in: window, expectedItems: store.turns.count + 1, timeout: .seconds(20))
            else {
                PerfHarness.tearDown(window)
                throw HarnessError(description: "\(agentId)'s transcript never appeared")
            }
            _ = await PerfHarness.waitUntilSettled(
                collectionView, engine: engine, timeout: .seconds(15))
            latencies.append((CACurrentMediaTime() - switchStartedAt) * 1000)
            footprints.append(PerfHarness.mb(PerfMemory.footprintBytes()))
            for (key, value) in PerfHarness.drainBodies() {
                bodiesTotal[key, default: 0] += value
            }
            window.rootViewController = nil
            host.view.removeFromSuperview()
            try? await Task.sleep(for: .milliseconds(40))
        }
        try? await Task.sleep(for: .milliseconds(200))
        let stats = probe.stop()
        let peakMB = memory.stop()
        let elapsedMs = (CACurrentMediaTime() - startedAt) * 1000
        PerfHarness.tearDown(window)
        try? await Task.sleep(for: .milliseconds(300))

        let growth = (footprints.last ?? 0) - (footprints.first ?? 0)
        notes.append(
            "switch run \(repetition + 1): \(latencies.count) switches, median "
                + "\(format(PerfHarness.median(latencies))) ms, p95 "
                + "\(format(PerfHarness.percentile(latencies, 0.95))) ms, memory "
                + "\(format(growth, 1)) MB growth")
        return [
            "switchMedianMs": PerfHarness.median(latencies),
            "switchP95Ms": PerfHarness.percentile(latencies, 0.95),
            "switchWorstMs": latencies.max() ?? 0,
            "memoryGrowthMB": growth,
            "switchPassMs": elapsedMs,
            "agents": Self.switchAgentCount,
            "turnsPerAgent": Self.switchTurns,
            "frames": stats.json,
            "peakMB": peakMB,
            "bodies": bodiesTotal,
        ]
    }

    private func sidebarRun(_ repetition: Int) async throws -> [String: Any] {
        _ = PerfHarness.drainBodies()
        UserDefaults.standard.removeObject(forKey: "paseo.sidebar.collapsedProjects")
        UserDefaults.standard.removeObject(forKey: "paseo.sidebar.hiddenWorkspaces")
        let client = try makeClient(
            host: "sb", agents: Self.sidebarAgentCount, workspaces: Self.sidebarWorkspaceCount)
        let session = try await startSession(client)
        guard
            await PerfHarness.waitUntil(
                timeout: .seconds(15),
                {
                    session.agents.count == Self.sidebarAgentCount
                        && session.workspaceDirectory.workspaces.count == Self.sidebarWorkspaceCount
                        && session.workspaceDirectory.hasLoaded
                }
            )
        else {
            throw HarnessError(
                description: "the sidebar directory loaded \(session.agents.count) agents / "
                    + "\(session.workspaceDirectory.workspaces.count) workspaces")
        }

        // A second, empty host makes the sidebar's All-hosts section render every one of the 300
        // agents as a scrollable row (with one host the section is intentionally hidden and the
        // directory below is the whole fleet). The 300 agents stay spread over 20 workspaces.
        let secondClient = try makeClient(host: "sb2", agents: 0, workspaces: 1)
        let secondSession = HostSession(client: secondClient)
        await secondSession.start()
        if let info = try? PerfFixtures.serverInfo(serverId: "srv-perf-2") {
            secondClient.push(.connected(info))
        }
        _ = await PerfHarness.waitUntil(timeout: .seconds(10)) {
            secondSession.serverInfo?.serverId == "srv-perf-2"
        }
        let fleet = HostFleet()
        let primaryHost = UUID()
        fleet.attach(
            session, id: primaryHost, label: "Studio", serverID: "srv-perf", asPrimary: true)
        fleet.attach(
            secondSession, id: UUID(), label: "Build box", serverID: "srv-perf-2",
            asPrimary: false)
        // The All-hosts section re-derives this on every observed agent change, so its cost is a
        // direct part of the scroll/update load. Time it off the measured window.
        let aggregationStart = CACurrentMediaTime()
        for _ in 0..<50 { _ = fleet.aggregatedAgents }
        let aggregationUs = (CACurrentMediaTime() - aggregationStart) / 50 * 1_000_000

        let sidebar = PaseoSidebar(
            session: session, selectedAgentId: nil, onSelectAgent: { _ in },
            onRecoverWorkspace: { _ in }, onNewSession: { _ in }, onNewAgent: { _ in },
            onOpenWorkspaceTerminal: { _, _ in }, currentWorkspaceId: nil, onDisconnect: {},
            onTogglePanel: nil, addProjectRequest: .constant(false))
            .environment(\.hostFleet, Optional(fleet))
            .environment(\.hostSwitch, Optional(HostSwitchContext()))
        let probe = PerfFrameProbe()
        let memory = PerfMemoryProbe()
        probe.start()
        memory.start()
        defer {
            _ = probe.stop()
            _ = memory.stop()
        }
        let startedAt = CACurrentMediaTime()
        let (window, _) = PerfHarness.makeWindow(sidebar)
        let firstFrame = await PerfHarness.firstFrame(probe, since: startedAt)
        guard
            await PerfHarness.waitUntil(
                timeout: .seconds(10),
                {
                    PerfHarness.all(UIScrollView.self, in: window).contains {
                        $0.contentSize.height > $0.bounds.height + 100
                    }
                }
            ),
            let scrollView = PerfHarness.all(UIScrollView.self, in: window)
                .max(by: { $0.contentSize.height < $1.contentSize.height })
        else {
            PerfHarness.tearDown(window)
            throw HarnessError(description: "the sidebar never produced a scrollable directory")
        }
        let maximumOffset = max(
            scrollView.contentSize.height - scrollView.bounds.height, 0)

        // Live agent churn while the list scrolls: the sidebar's derivations re-run on every update.
        let updates = Task { @MainActor in
            for index in 0..<50 {
                if let update = try? PerfFixtures.agentUpdate(
                    agentId: "sb-\(index % Self.sidebarAgentCount)",
                    workspaceId: "ws-\(index % Self.sidebarWorkspaceCount)",
                    running: index % 3 == 0, index: index)
                {
                        client.pushEvent(.agentUpdate(update))
                    }
                    try? await Task.sleep(for: .milliseconds(75))
                }
            }
            let scrollStartedAt = CACurrentMediaTime()
            let step: CGFloat = 60
            var offset: CGFloat = 0
            while offset < maximumOffset {
                offset = min(offset + step, maximumOffset)
                scrollView.contentOffset = CGPoint(x: 0, y: offset)
                try? await Task.sleep(for: .milliseconds(16))
            }
            while offset > 0 {
                offset = max(offset - step, 0)
                scrollView.contentOffset = CGPoint(x: 0, y: offset)
                try? await Task.sleep(for: .milliseconds(16))
            }
            await updates.value
            let scrollSeconds = CACurrentMediaTime() - scrollStartedAt
            try? await Task.sleep(for: .milliseconds(300))

            let stats = probe.stop()
            let peakMB = memory.stop()
            let bodies = PerfHarness.drainBodies()
            PerfHarness.tearDown(window)
            try? await Task.sleep(for: .milliseconds(300))

            notes.append(
                "sidebar run \(repetition + 1): \(session.agents.count) agents over \(fleet.hosts.count) hosts, "
                    + "\(session.workspaceDirectory.workspaces.count) workspaces, content "
                    + "\(Int(scrollView.contentSize.height)) pt, viewport "
                    + "\(Int(scrollView.bounds.height)) pt, first frame "
                    + "\(format(firstFrame ?? -1)) ms")
            return [
                "firstFrameMs": firstFrame ?? -1,
                "aggregationUs": aggregationUs,
                "scrollSeconds": scrollSeconds,
                "contentHeight": Double(scrollView.contentSize.height),
                "viewportHeight": Double(scrollView.bounds.height),
                "agents": session.agents.count,
                "workspaces": session.workspaceDirectory.workspaces.count,
                "frames": stats.json,
                "peakMB": peakMB,
                "bodies": bodies,
            ]
        }

        private func streamRun(_ repetition: Int) async throws -> [String: Any] {
            _ = PerfHarness.drainBodies()
            let page = try SyntheticHistory.page(turns: 6, runningTail: true)
            let client = try makeClient(
                host: "agent", agents: 1, workspaces: 1, pages: ["agent-1": page])
            let session = try await startSession(client)
            let store = session.conversation(for: "agent-1")
            guard
                await PerfHarness.waitUntil(
                    timeout: .seconds(10),
                    {
                    store.phase == .ready && store.turns.count == 6
                }
            )
        else { throw HarnessError(description: "the streaming store never became ready") }

        let (window, _) = PerfHarness.makeWindow(ChatScreen(session: session, store: store))
        guard
            let (collectionView, engine) = await PerfHarness.waitForTranscript(
                in: window, expectedItems: store.turns.count + 1, timeout: .seconds(20))
        else {
            PerfHarness.tearDown(window)
            throw HarnessError(description: "the streaming transcript never appeared")
        }
        _ = await PerfHarness.waitUntilSettled(collectionView, engine: engine)
        try? await Task.sleep(for: .milliseconds(300))

        var offsetWrites = 0
        var invalidations = 0
        TranscriptProbe.sink = { event in
            switch event {
            case .offsetWrite: offsetWrites += 1
            case .invalidation: invalidations += 1
            case .dequeue: break
            }
        }
        defer {
            TranscriptProbe.sink = nil
            TranscriptProbe.simulatedDragging = false
            TranscriptProbe.simulatedDecelerating = false
        }

        let reply = streamReply()
        let characters = Array(reply)
        let chunkSize = 4
        let probe = PerfFrameProbe()
        let memory = PerfMemoryProbe()
        probe.start()
        memory.start()
        defer {
            _ = probe.stop()
            _ = memory.stop()
        }
        let startedAt = CACurrentMediaTime()
        var applyTimes: [Double] = []
        var previousFrames: [Int: CGFloat] = [:]
        var drawnMoves = 0
        var drawnMax = 0.0
        var chunkCount = 0

        var index = 0
        while index < characters.count {
            let end = min(index + chunkSize, characters.count)
            let chunk = String(characters[index..<end])
            index = end
            chunkCount += 1
            let seq = store.timeline.nextSeq ?? 1
            let payload = try PerfFixtures.streamDelta(
                agentId: "agent-1", turnId: "turn-5", seq: seq, text: chunk)
            let applyStartedAt = CACurrentMediaTime()
            let result = store.applyTimelineDeltas([payload])
            applyTimes.append((CACurrentMediaTime() - applyStartedAt) * 1000)
            switch result {
            case .applied, .unchanged:
                break
            case .gap:
                throw HarnessError(description: "a streamed delta opened a seq gap")
            case .epochChanged:
                throw HarnessError(description: "a streamed delta changed the epoch")
            }
            try? await Task.sleep(for: .milliseconds(16))
            // Sampling every fifth delta keeps the harness's own read of the cell frames out of
            // most frames; movement over five deltas is still caught.
            if chunkCount % 5 == 0 {
                var frames: [Int: CGFloat] = [:]
                for cell in collectionView.visibleCells {
                    guard let indexPath = collectionView.indexPath(for: cell) else { continue }
                    frames[indexPath.item] = cell.frame.minY
                }
                var currentCount = 0
                for (item, y) in frames {
                    guard item < engine.items.count else { continue }
                    currentCount += 1
                    guard let previous = previousFrames[item] else { continue }
                    let movement = abs(Double(y - previous))
                    if movement > 0.5 {
                        drawnMoves += 1
                        drawnMax = max(drawnMax, movement)
                    }
                }
                if currentCount == 0 {
                    notes.append(
                        "stream run \(repetition + 1): no visible cells to compare at delta \(chunkCount)")
                }
                previousFrames = frames
            }
        }
        try? await Task.sleep(for: .milliseconds(300))
        let streamSeconds = CACurrentMediaTime() - startedAt
        let stats = probe.stop()
        let peakMB = memory.stop()
        let bodies = PerfHarness.drainBodies()
        PerfHarness.tearDown(window)
        try? await Task.sleep(for: .milliseconds(300))

        notes.append(
            "stream run \(repetition + 1): \(chunkCount) deltas, \(characters.count) chars, apply "
                + "p50 \(format(PerfHarness.median(applyTimes))) ms, p95 "
                + "\(format(PerfHarness.percentile(applyTimes, 0.95))) ms, drawn moves \(drawnMoves)")
        return [
            "applyP95Ms": PerfHarness.percentile(applyTimes, 0.95),
            "applyP50Ms": PerfHarness.median(applyTimes),
            "applyMaxMs": applyTimes.max() ?? 0,
            "deltas": chunkCount,
            "replyChars": characters.count,
            "drawnMoves": drawnMoves,
            "drawnMaxPx": drawnMax,
            "offsetWrites": offsetWrites,
            "invalidations": invalidations,
            "streamSeconds": streamSeconds,
            "frames": stats.json,
            "peakMB": peakMB,
            "bodies": bodies,
        ]
    }

    private func terminalRun(_ repetition: Int) async throws -> [String: Any] {
        _ = PerfHarness.drainBodies()
        let client = HarnessTerminalDaemonClient()
        let store = TerminalsStore(client: client)
        let info = try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(
                #"{"serverId":"perf-terminal","features":{"terminal-restore-modes":true,"terminal-size-ownership":true}}"#
                    .utf8))
        await store.handle(connection: .connected(info))
        let selection = HarnessStageSelection(selected: "t1")
        let (window, _) = PerfHarness.makeWindow(
            HarnessTerminalStageScreen(store: store, selection: selection, terminalIds: ["t1"]))
        guard
            await PerfHarness.waitUntil(
                timeout: .seconds(10),
                {
                    client.slot(for: "t1") != nil
                        && PerfHarness.find(PaseoTerminalSurface.self, in: window) != nil
                }
            ),
            let slot = client.slot(for: "t1"),
            let surface = PerfHarness.find(PaseoTerminalSurface.self, in: window)
        else {
            PerfHarness.tearDown(window)
            throw HarnessError(description: "the terminal never attached")
        }
        try? await Task.sleep(for: .milliseconds(400))

        let probe = PerfFrameProbe()
        let memory = PerfMemoryProbe()
        probe.start()
        memory.start()
        defer {
            _ = probe.stop()
            _ = memory.stop()
        }
        let startedAt = CACurrentMediaTime()
        var sentBytes = 0
        var chunkIndex = 0
        while sentBytes < Self.terminalFloodBytes {
            let chunk = floodChunk(chunkIndex)
            chunkIndex += 1
            store.handle(
                binaryFrame: TerminalStreamFrame(
                    opcode: .output, slot: slot, payload: Data(chunk.utf8)).encoded)
            sentBytes += chunk.utf8.count
            try? await Task.sleep(for: .milliseconds(2))
        }
        store.handle(
            binaryFrame: TerminalStreamFrame(
                opcode: .output, slot: slot, payload: Data("FLOOD-END\r\n".utf8)).encoded)
        let drainStartedAt = CACurrentMediaTime()
        let endMarkerSeen = await PerfHarness.waitUntil(
            timeout: .seconds(15), interval: .milliseconds(50)
        ) {
            surface.visibleRowsText(0..<200).joined(separator: "\n").contains("FLOOD-END")
        }
        let feedDrainMs = (CACurrentMediaTime() - drainStartedAt) * 1000
        if !endMarkerSeen { notes.append("terminal run \(repetition + 1): flood end marker not visible") }

        var inputLatencies: [Double] = []
        for index in 0..<20 {
            let before = client.typed(for: "t1").joined().count
            let mark = CACurrentMediaTime()
            surface.insertText("x")
            let arrived = await PerfHarness.waitUntil(
                timeout: .seconds(2), interval: .milliseconds(1)
            ) {
                client.typed(for: "t1").joined().count > before
            }
            if arrived { inputLatencies.append((CACurrentMediaTime() - mark) * 1000) }
            if index % 4 == 0 { try? await Task.sleep(for: .milliseconds(20)) }
        }
        try? await Task.sleep(for: .milliseconds(150))
        let floodSeconds = CACurrentMediaTime() - startedAt
        let stats = probe.stop()
        let peakMB = memory.stop()
        let bodies = PerfHarness.drainBodies()
        PerfHarness.tearDown(window)
        try? await Task.sleep(for: .milliseconds(300))

        if inputLatencies.count < 15 {
            harnessFailures.append(
                "terminal run \(repetition + 1): only \(inputLatencies.count) keystrokes reached "
                    + "the PTY after the flood")
        }

        notes.append(
            "terminal run \(repetition + 1): \(sentBytes / 1024) KB in \(chunkIndex) frames, input "
                + "p50 \(format(PerfHarness.median(inputLatencies))) ms, p95 "
                + "\(format(PerfHarness.percentile(inputLatencies, 0.95))) ms, drain "
                + "\(format(feedDrainMs)) ms")
        return [
            "inputP95Ms": PerfHarness.percentile(inputLatencies, 0.95),
            "inputP50Ms": PerfHarness.median(inputLatencies),
            "inputMaxMs": inputLatencies.max() ?? 0,
            "floodSeconds": floodSeconds,
            "floodKB": Double(sentBytes / 1024),
            "chunks": chunkIndex,
            "feedDrainMs": feedDrainMs,
            "frames": stats.json,
            "peakMB": peakMB,
            "bodies": bodies,
        ]
    }

    private func composerRun(_ repetition: Int) async throws -> [String: Any] {
        _ = PerfHarness.drainBodies()
        let page = try PerfFixtures.timelinePage(agentId: "comp-0", turns: 2)
        let client = try makeClient(
            host: "comp", agents: 1, workspaces: 1, pages: ["comp-0": page])
        let session = try await startSession(client)
        let store = session.conversation(for: "comp-0")
        guard
            await PerfHarness.waitUntil(
                timeout: .seconds(10),
                {
                    store.phase == .ready
                }
            )
        else { throw HarnessError(description: "the composer conversation never became ready") }
        let draft = longDraft()
        store.draft = draft

        let (window, _) = PerfHarness.makeWindow(ChatScreen(session: session, store: store))
        guard
            await PerfHarness.waitUntil(
                timeout: .seconds(10),
                {
                    PerfHarness.find(ComposerUITextView.self, in: window) != nil
                }
            ),
            let textView = PerfHarness.find(ComposerUITextView.self, in: window)
        else {
            PerfHarness.tearDown(window)
            throw HarnessError(description: "the composer never mounted")
        }
        _ = textView.becomeFirstResponder()
        try? await Task.sleep(for: .milliseconds(300))

        let probe = PerfFrameProbe()
        let memory = PerfMemoryProbe()
        probe.start()
        memory.start()
        defer {
            _ = probe.stop()
            _ = memory.stop()
        }
        let draftLengthBefore = store.draft.count
        var latencies: [Double] = []
        for _ in 0..<40 {
            let before = probe.count
            let mark = CACurrentMediaTime()
            textView.insertText("x")
            if let latency = await probe.nextFrameLatency(after: before, since: mark) {
                latencies.append(latency * 1000)
            }
        }
        try? await Task.sleep(for: .milliseconds(150))
        let stats = probe.stop()
        let peakMB = memory.stop()
        let bodies = PerfHarness.drainBodies()
        let draftLengthAfter = store.draft.count
        PerfHarness.tearDown(window)
        try? await Task.sleep(for: .milliseconds(300))

        if draftLengthAfter <= draftLengthBefore {
            harnessFailures.append(
                "composer run \(repetition + 1): insertText did not reach the store's draft "
                    + "(\(draftLengthBefore) -> \(draftLengthAfter))")
        }
        if latencies.count < 30 {
            harnessFailures.append(
                "composer run \(repetition + 1): only \(latencies.count) keystrokes produced a frame")
        }
        notes.append(
            "composer run \(repetition + 1): \(latencies.count) keystrokes, p50 "
                + "\(format(PerfHarness.median(latencies))) ms, p95 "
                + "\(format(PerfHarness.percentile(latencies, 0.95))) ms")
        return [
            "keystrokeP95Ms": PerfHarness.percentile(latencies, 0.95),
            "keystrokeP50Ms": PerfHarness.median(latencies),
            "keystrokeMaxMs": latencies.max() ?? 0,
            "keystrokes": latencies.count,
            "draftChars": draftLengthBefore,
            "draftGrew": draftLengthAfter > draftLengthBefore,
            "frames": stats.json,
            "peakMB": peakMB,
            "bodies": bodies,
        ]
    }

    // MARK: Fixtures

    private func makeClient(
        host: String, agents: Int, workspaces: Int,
        pages: [String: FetchAgentTimelineRequest.Response] = [:],
        pageData: [String: Data] = [:]
    ) throws -> PerfDaemonClient {
        let workspaceCount = max(workspaces, 1)
        return PerfDaemonClient(
            agents: try PerfFixtures.agentsResponse(
                host: host, count: agents, workspaces: workspaceCount),
            projects: try PerfFixtures.projectsResponse(count: workspaceCount),
            workspaces: try PerfFixtures.workspacesResponse(
                count: workspaceCount, agentsPerWorkspace: max(agents / workspaceCount, 1)),
            pages: pages, pageData: pageData)
    }

    private func startSession(_ client: PerfDaemonClient) async throws -> HostSession {
        let session = HostSession(client: client)
        await session.start()
        client.push(.connected(try PerfFixtures.serverInfo(serverId: "srv-perf")))
        _ = await PerfHarness.waitUntil(timeout: .seconds(10)) {
            session.serverInfo?.serverId == "srv-perf"
        }
        return session
    }

    private func longDraft() -> String {
        var lines: [String] = []
        for index in 0..<40 {
            lines.append(
                "Line \(index): the composer keeps its height and its controls while this draft "
                    + "grows, and every keystroke re-evaluates only the parts that changed.")
        }
        return lines.joined(separator: "\n")
    }

    private func streamReply() -> String {
        var rng = SplitMix64(seed: 0xBEEF_CAFE)
        var text: [String] = [
            "## Streaming response",
            "",
            SyntheticText.paragraph(&rng, sentences: 3),
            "",
            SyntheticText.tableRows(&rng, rows: 8),
            "",
            SyntheticText.codeBlock(&rng, lines: 30),
            "",
        ]
        for index in 0..<30 {
            text.append("- " + SyntheticText.sentence(&rng, words: 7 + index % 9))
        }
        text.append("")
        text.append(SyntheticText.paragraph(&rng, sentences: 4))
        text.append("")
        text.append(SyntheticText.tableRows(&rng, rows: 6))
        text.append("")
        text.append(SyntheticText.codeBlock(&rng, lines: 24))
        return text.joined(separator: "\n")
    }

    private func floodChunk(_ index: Int) -> String {
        var lines: [String] = []
        for line in 0..<45 {
            let colour = "\u{1b}[3\(line % 7)m"
            lines.append(
                "\(colour)flood \(index).\(line) "
                    + String(repeating: "x", count: 48) + "\u{1b}[0m\r\n")
        }
        if index % 64 == 63 {
            lines.append("flood marker \(index)\r\n")
        } else {
            lines.append("flood \(index)\r\n")
        }
        return lines.joined()
    }

    private func format(_ value: Double, _ digits: Int = 2) -> String {
        String(format: "%.\(digits)f", value)
    }
}
