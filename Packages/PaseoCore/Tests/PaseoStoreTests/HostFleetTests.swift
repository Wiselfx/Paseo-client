import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

@Suite @MainActor
struct HostFleetTests {
    /// One session whose directory returns exactly one agent with the given facts.
    private func session(
        agentID: String, title: String, running: Bool, updatedAt: String
    ) async throws -> HostSession {
        let client = FakeDaemonClient()
        var response = try Load.agents()
        var entry = try #require(response.entries.first)
        entry.agent.id = agentID
        entry.agent.title = title
        entry.agent.status = running ? .running : .idle
        entry.agent.updatedAt = updatedAt
        entry.agent.archivedAt = nil
        response.entries = [entry]
        let answer = response
        client.onFetchAgents { _ in answer }
        let session = HostSession(client: client)
        await session.start()
        return session
    }

    @Test func aggregatesAgentsAcrossHostsWithHostIdentity() async throws {
        let hostA = UUID()
        let hostB = UUID()
        let fleet = HostFleet()
        fleet.attach(
            try await session(
                agentID: "same-id", title: "On A", running: false,
                updatedAt: "2026-01-02T00:00:00.000Z"),
            id: hostA, label: "MacBook", serverID: "srv-a", asPrimary: true)
        fleet.attach(
            try await session(
                agentID: "same-id", title: "On B", running: false,
                updatedAt: "2026-01-01T00:00:00.000Z"),
            id: hostB, label: "Linux box", serverID: "srv-b", asPrimary: false)

        let agents = fleet.aggregatedAgents
        #expect(agents.count == 2, "the same agent id on two hosts must not collapse")
        #expect(Set(agents.map(\.id)).count == 2)
        #expect(agents[0].hostLabel == "MacBook")
        #expect(agents[0].serverID == "srv-a")
        #expect(agents[1].hostLabel == "Linux box")
        #expect(fleet.hasMultipleHosts)
    }

    @Test func sortsRunningFirstThenNewestActivity() async throws {
        let fleet = HostFleet()
        let clientA = FakeDaemonClient()
        var responseA = try Load.agents()
        let template = try #require(responseA.entries.first)
        var idleOld = template
        idleOld.agent.id = "idle-old"
        idleOld.agent.status = .idle
        idleOld.agent.updatedAt = "2026-02-01T00:00:00.000Z"
        var runningOlder = template
        runningOlder.agent.id = "running"
        runningOlder.agent.status = .running
        runningOlder.agent.updatedAt = "2025-01-01T00:00:00.000Z"
        responseA.entries = [idleOld, runningOlder]
        let answerA = responseA
        clientA.onFetchAgents { _ in answerA }
        let sessionA = HostSession(client: clientA)
        await sessionA.start()

        let clientB = FakeDaemonClient()
        var responseB = try Load.agents()
        var newest = try #require(responseB.entries.first)
        newest.agent.id = "newest"
        newest.agent.status = .idle
        newest.agent.updatedAt = "2026-03-01T00:00:00.000Z"
        responseB.entries = [newest]
        let answerB = responseB
        clientB.onFetchAgents { _ in answerB }
        let sessionB = HostSession(client: clientB)
        await sessionB.start()

        fleet.attach(sessionA, id: UUID(), label: "A", serverID: nil, asPrimary: true)
        fleet.attach(sessionB, id: UUID(), label: "B", serverID: nil, asPrimary: false)

        #expect(fleet.aggregatedAgents.map(\.agentID) == ["running", "newest", "idle-old"])
    }

    @Test func oneHostIsNotTheAllHostsCase() async throws {
        let fleet = HostFleet()
        fleet.attach(
            try await session(
                agentID: "solo", title: "Only", running: false,
                updatedAt: "2026-01-01T00:00:00.000Z"),
            id: UUID(), label: "Solo Mac", serverID: "srv-solo", asPrimary: true)

        #expect(fleet.hasMultipleHosts == false, "the All-hosts surfaces stay hidden for one host")
        #expect(fleet.aggregatedAgents.map(\.agentID) == ["solo"])
    }

    /// b6220fd9c6: the host pickers read the saved appearance and any rename from the fleet, so a
    /// Settings change shows without a reconnect.
    @Test func theFleetCarriesEachHostsSavedAppearanceAndUpdatesIt() async throws {
        let hostID = UUID()
        let fleet = HostFleet()
        let appearance = HostAppearance(color: .teal, icon: "laptop")
        fleet.attach(
            try await session(
                agentID: "a", title: "On A", running: false,
                updatedAt: "2026-01-01T00:00:00.000Z"),
            id: hostID, label: "Studio", serverID: "srv-a", asPrimary: true,
            appearance: appearance)

        #expect(fleet.host(for: hostID)?.appearance == appearance)
        let renamed = HostAppearance(color: .violet, icon: nil)
        fleet.updateHost(id: hostID, label: "Studio Mac", appearance: renamed)
        #expect(fleet.host(for: hostID)?.label == "Studio Mac")
        #expect(fleet.host(for: hostID)?.appearance == renamed)
    }

    @Test func aSecondHostForTheSameDaemonReplacesTheFirst() async throws {
        let hostA = UUID()
        let hostB = UUID()
        let fleet = HostFleet()
        fleet.attach(
            try await session(
                agentID: "a", title: "On the old row", running: false,
                updatedAt: "2026-01-02T00:00:00.000Z"),
            id: hostA, label: "Old row", serverID: "same-daemon", asPrimary: true)
        fleet.attach(
            try await session(
                agentID: "b", title: "On the new row", running: false,
                updatedAt: "2026-01-01T00:00:00.000Z"),
            id: hostB, label: "New row", serverID: "same-daemon", asPrimary: false)

        #expect(fleet.hosts.map(\.id) == [hostB], "one daemon keeps one host row")
        #expect(fleet.sessions.count == 1)
        #expect(fleet.session(for: hostA) == nil)
        #expect(fleet.primaryHostID == hostB)
        #expect(fleet.aggregatedAgents.map(\.agentID) == ["b"])
        #expect(fleet.hasMultipleHosts == false, "one daemon is not the All-hosts case")
    }

    @Test func excludesArchivedAgents() async throws {
        let client = FakeDaemonClient()
        var response = try Load.agents()
        var entry = try #require(response.entries.first)
        entry.agent.archivedAt = "2026-01-01T00:00:00.000Z"
        response.entries = [entry]
        let answer = response
        client.onFetchAgents { _ in answer }
        let session = HostSession(client: client)
        await session.start()

        let fleet = HostFleet()
        fleet.attach(session, id: UUID(), label: "A", serverID: nil, asPrimary: true)
        #expect(fleet.aggregatedAgents.isEmpty)
    }

    @Test func excludesBackgroundAgents() async throws {
        let client = FakeDaemonClient()
        var response = try Load.agents()
        var entry = try #require(response.entries.first)
        entry.agent.background = true
        response.entries = [entry]
        let answer = response
        client.onFetchAgents { _ in answer }
        let session = HostSession(client: client)
        await session.start()

        let fleet = HostFleet()
        fleet.attach(session, id: UUID(), label: "A", serverID: nil, asPrimary: true)
        #expect(fleet.aggregatedAgents.isEmpty, "background agents are hidden, like upstream")
    }

    @Test func sortsOnLastActivityWhenTheDaemonSendsIt() async throws {
        let client = FakeDaemonClient()
        var response = try Load.agents()
        let template = try #require(response.entries.first)
        var oldUpdated = template
        oldUpdated.agent.id = "old-updated-new-activity"
        oldUpdated.agent.status = .idle
        oldUpdated.agent.updatedAt = "2026-01-01T00:00:00.000Z"
        oldUpdated.agent.lastActivityAt = "2026-07-01T00:00:00.000Z"
        var newUpdated = template
        newUpdated.agent.id = "new-updated"
        newUpdated.agent.status = .idle
        newUpdated.agent.updatedAt = "2026-06-01T00:00:00.000Z"
        newUpdated.agent.lastActivityAt = nil
        response.entries = [oldUpdated, newUpdated]
        let answer = response
        client.onFetchAgents { _ in answer }
        let session = HostSession(client: client)
        await session.start()

        let fleet = HostFleet()
        fleet.attach(session, id: UUID(), label: "A", serverID: nil, asPrimary: true)
        #expect(
            fleet.aggregatedAgents.map(\.agentID)
                == ["old-updated-new-activity", "new-updated"],
            "the directory's lastActivityAt wins over a newer updatedAt")
    }

    @Test func detachingThePrimarySelectsTheNextHost() async throws {
        let sessionA = try await session(
            agentID: "a", title: "A", running: false, updatedAt: "2026-01-01T00:00:00.000Z")
        let sessionB = try await session(
            agentID: "b", title: "B", running: false, updatedAt: "2026-01-01T00:00:00.000Z")
        let hostA = UUID()
        let hostB = UUID()
        let fleet = HostFleet()
        fleet.attach(sessionA, id: hostA, label: "A", serverID: nil, asPrimary: true)
        fleet.attach(sessionB, id: hostB, label: "B", serverID: nil, asPrimary: false)

        fleet.detach(hostA)

        #expect(fleet.primaryHostID == hostB)
        #expect(fleet.primary === sessionB)
        #expect(fleet.aggregatedAgents.map(\.agentID) == ["b"])
    }

    // MARK: Shell decision (SA47)

    @Test func removingTheCurrentHostTracksTheBackgroundHostThatLands() async throws {
        let hostA = UUID()
        let hostB = UUID()
        let fleet = HostFleet()
        fleet.attach(
            try await session(
                agentID: "a", title: "A", running: false, updatedAt: "2026-01-01T00:00:00.000Z"),
            id: hostA, label: "A", serverID: "srv-a", asPrimary: true)

        // `removeHost` on the current host while B's background connect is still in flight:
        // the row and session are gone, so the shell has no host and nothing is primary.
        fleet.detach(hostA)
        #expect(
            HostFleet.shellDecision(
                primaryHostID: fleet.primaryHostID, shellHostID: nil, savedHostIDs: [hostB])
                == .idle,
            "with nothing connected the shell shows the connect screen")

        // B's background connect lands; because there was no primary, attach promotes it.
        fleet.attach(
            try await session(
                agentID: "b", title: "B", running: false, updatedAt: "2026-01-01T00:00:00.000Z"),
            id: hostB, label: "B", serverID: "srv-b", asPrimary: false)
        #expect(fleet.primaryHostID == hostB)
        #expect(
            HostFleet.shellDecision(
                primaryHostID: fleet.primaryHostID, shellHostID: nil, savedHostIDs: [hostB])
                == .switchTo(hostB),
            "a nil current host id must not skip the follow-the-fleet repair")
        // A stale id for the removed host is repaired the same way.
        #expect(
            HostFleet.shellDecision(
                primaryHostID: fleet.primaryHostID, shellHostID: hostA, savedHostIDs: [hostB])
                == .switchTo(hostB))
    }

    @Test func disconnectAllLeavesTheShellIdle() async throws {
        let fleet = HostFleet()
        fleet.attach(
            try await session(
                agentID: "a", title: "A", running: false, updatedAt: "2026-01-01T00:00:00.000Z"),
            id: UUID(), label: "A", serverID: "srv-a", asPrimary: true)
        fleet.removeAll()

        #expect(fleet.primaryHostID == nil)
        #expect(
            HostFleet.shellDecision(
                primaryHostID: fleet.primaryHostID, shellHostID: nil, savedHostIDs: [])
                == .idle)
        // Even a stale shell id cannot keep a removed session on screen.
        #expect(
            HostFleet.shellDecision(
                primaryHostID: nil, shellHostID: UUID(), savedHostIDs: [])
                == .idle)
    }

    @Test func theShellStaysPutOnThePrimaryItAlreadyRenders() {
        let host = UUID()
        #expect(
            HostFleet.shellDecision(
                primaryHostID: host, shellHostID: host, savedHostIDs: [host]) == .keep)
        // A primary with no saved row cannot be followed; the shell returns to setup.
        #expect(
            HostFleet.shellDecision(
                primaryHostID: host, shellHostID: host, savedHostIDs: []) == .idle)
    }

    @Test func anErrorWithNoLabelForAnUnknownHostIsIgnored() {
        let fleet = HostFleet()
        let id = UUID()

        // No row and no label to create one: nothing could surface, so nothing is recorded.
        fleet.reportConnectionError("Offline.", for: id)
        #expect(fleet.connectionErrors.isEmpty)
        #expect(fleet.failedHosts.isEmpty)
        #expect(fleet.hosts.isEmpty)

        // A label creates the status row the error is shown on.
        fleet.reportConnectionError("Offline.", for: id, label: "MacBook")
        #expect(fleet.failedHosts.map(\.id) == [id])
        #expect(fleet.connectionError(for: id) == "Offline.")
    }

    @Test func oneHostReconnectingLeavesTheOtherHostsAgentsAlone() async throws {
        let clientA = FakeDaemonClient()
        var responseA = try Load.agents()
        var entryA = try #require(responseA.entries.first)
        entryA.agent.id = "a"
        responseA.entries = [entryA]
        let answerA = responseA
        clientA.onFetchAgents { _ in answerA }
        let sessionA = HostSession(client: clientA)
        await sessionA.start()

        let clientB = FakeDaemonClient()
        var responseB = try Load.agents()
        var entryB = try #require(responseB.entries.first)
        entryB.agent.id = "b"
        responseB.entries = [entryB]
        let answerB = responseB
        clientB.onFetchAgents { _ in answerB }
        let sessionB = HostSession(client: clientB)
        await sessionB.start()

        let fleet = HostFleet()
        fleet.attach(sessionA, id: UUID(), label: "A", serverID: nil, asPrimary: true)
        fleet.attach(sessionB, id: UUID(), label: "B", serverID: nil, asPrimary: false)
        #expect(fleet.aggregatedAgents.count == 2)

        let fetchesBeforeA = clientA.requests(FetchAgentsRequest.self).count
        let fetchesBeforeB = clientB.requests(FetchAgentsRequest.self).count

        let info = try Load.serverInfo()
        let reconnecting = ConnectionState.reconnecting(attempt: 1, lastError: .timeout)
        clientA.push(reconnecting)
        let sawReconnect = await eventually { sessionA.connection == reconnecting }
        #expect(sawReconnect)
        clientA.push(.connected(info))
        let resynced = await eventually {
            clientA.requests(FetchAgentsRequest.self).count > fetchesBeforeA
        }
        #expect(resynced)

        #expect(clientB.requests(FetchAgentsRequest.self).count == fetchesBeforeB)
        let keptBoth = await eventually { fleet.aggregatedAgents.count == 2 }
        #expect(keptBoth)
        #expect(Set(fleet.aggregatedAgents.map(\.agentID)) == Set(["a", "b"]))
    }
}
