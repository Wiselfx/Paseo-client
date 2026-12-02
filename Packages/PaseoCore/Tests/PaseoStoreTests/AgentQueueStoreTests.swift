import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// The host's durable queue: hydration, sequence folding, reconnect catch-up, and the command
/// guards (upstream 6fffbb8c18; `packages/client/src/sync/registry.ts`,
/// `packages/app/src/agent-queue/model.ts`).
@Suite @MainActor
struct AgentQueueStoreTests {
    private func serverInfo(_ supported: Bool) throws -> ServerInfo {
        try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(
                #"{"serverId":"host","features":{"agentMessageQueue":\#(supported)}}"#.utf8))
    }

    private func itemJSON(
        id: String, seq: Int, text: String = "text", state: String = "queued"
    ) -> String {
        """
        {"id":"\(id)","seq":\(seq),"enqueuedAt":"2026-11-30T08:00:00.000Z","text":"\(text)",
         "sender":{"kind":"user"},"held":false,"state":"\(state)"}
        """
    }

    /// A versioned collection item: the wrapper the wire carries around each value.
    private func versioned(_ item: String, seq: Int) -> String {
        #"{"seq":\#(seq),"value":\#(item)}"#
    }

    private func updateData(
        subscriptionId: String = "sub-1", epoch: String = "e1", prevSeq: Int, seq: Int,
        upserts: [String] = [], removals: [String] = [], held: Bool? = nil
    ) -> Data {
        let meta = held.map { #","meta":{"held":\#($0)}"# } ?? ""
        let json = """
            {"type":"session","message":{"type":"agent.queue.update","payload":{
              "subscriptionId":"\(subscriptionId)","epoch":"\(epoch)","prevSeq":\(prevSeq),
              "seq":\(seq),"event":{"upserts":[\(upserts.joined(separator: ","))],
              "removals":[\(removals.joined(separator: ","))]\(meta)}}}}
            """
        return Data(json.utf8)
    }

    private func snapshot(
        _ items: [(String, Int)], held: Bool = false, epoch: String = "e1",
        subscriptionId: String? = "sub-1"
    ) -> AgentQueueSyncRequest.Response {
        AgentQueueSyncRequest.Response(
            requestId: "sync",
            subscriptionId: subscriptionId,
            sync: AgentQueueSyncMeta(
                mode: "snapshot", epoch: epoch, headSeq: items.map { $0.1 }.max() ?? 0),
            snapshot: AgentQueueSnapshot(
                items: items.map {
                    AgentQueueVersionedItem(
                        seq: $0.1,
                        value: QueuedAgentMessage(
                            id: $0.0, seq: $0.1, enqueuedAt: "", text: "text",
                            sender: .user, held: held, state: .queued))
                },
                meta: AgentQueueMeta(held: held)))
    }

    private func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    // MARK: Gating

    @Test func supportedFollowsTheFeatureFlag() throws {
        let store = AgentQueueStore(client: FakeDaemonClient())
        store.serverInfoChanged(try serverInfo(false))
        #expect(!store.isSupported)
        store.serverInfoChanged(try serverInfo(true))
        #expect(store.isSupported)
        // A host that loses the feature drops its cursor.
        store.serverInfoChanged(try serverInfo(false))
        #expect(!store.isSupported)
        #expect(store.queue(for: "a1").isEmpty)
    }

    @Test func anOldHostIsNeverAsked() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(false))

        await store.activate(agentId: "a1")
        await store.resubscribe()

        #expect(client.requests(AgentQueueSyncRequest.self).isEmpty)
        #expect(store.queue(for: "a1").status == .idle)
    }

    // MARK: Sync

    @Test func snapshotHydratesTheQueueAndHeldFlag() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(true))
        let response = snapshot([("m1", 1), ("m2", 2)], held: true)
        client.on(AgentQueueSyncRequest.self) { _ in response }

        await store.activate(agentId: "a1")

        let queue = store.queue(for: "a1")
        #expect(queue.items.map(\.id) == ["m1", "m2"])
        #expect(queue.held)
        #expect(queue.epoch == "e1")
        #expect(queue.headSeq == 2)
        #expect(queue.status == .ready)
        let request = try #require(client.requests(AgentQueueSyncRequest.self).first)
        #expect(request.args.agentId == "a1")
        #expect(request.subscribe != nil)
        #expect(request.sync == nil, "a first open starts from a snapshot, not a cursor")
    }

    @Test func changesApplyBySequenceAndOlderValuesAreIgnored() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(true))
        let response = snapshot([("m1", 1), ("m2", 2)])
        client.on(AgentQueueSyncRequest.self) { _ in response }
        await store.activate(agentId: "a1")

        // A newer row appears and the first is removed.
        store.handle(
            messageType: "agent.queue.update",
            raw: updateData(
                prevSeq: 2, seq: 3,
                upserts: [versioned(itemJSON(id: "m3", seq: 3), seq: 3)],
                removals: [#"{"id":"m1","seq":3}"#], held: true))
        let afterChange = store.queue(for: "a1")
        #expect(afterChange.items.map(\.id) == ["m2", "m3"])
        #expect(afterChange.headSeq == 3)
        #expect(afterChange.held)

        // An update we already folded changes nothing.
        store.handle(
            messageType: "agent.queue.update",
            raw: updateData(
                prevSeq: 2, seq: 3,
                upserts: [versioned(itemJSON(id: "m4", seq: 3), seq: 3)]))
        #expect(store.queue(for: "a1").items.map(\.id) == ["m2", "m3"])

        // A stale value for a row we hold at a newer seq is ignored; a stale removal too.
        store.handle(
            messageType: "agent.queue.update",
            raw: updateData(
                prevSeq: 3, seq: 4,
                upserts: [versioned(itemJSON(id: "m2", seq: 1, text: "stale"), seq: 4)],
                removals: [#"{"id":"m2","seq":1}"#]))
        let afterStale = store.queue(for: "a1")
        #expect(afterStale.items.map(\.id) == ["m2", "m3"])
        #expect(afterStale.items.first?.text == "text")
    }

    @Test func aGapTriggersACatchUp() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(true))
        let initial = snapshot([("m1", 1), ("m2", 2)])
        let caughtUp = AgentQueueSyncRequest.Response(
            requestId: "sync",
            subscriptionId: "sub-1",
            sync: AgentQueueSyncMeta(mode: "changes", epoch: "e1", headSeq: 5),
            delta: AgentQueueDelta(
                upserts: [
                    AgentQueueVersionedItem(
                        seq: 5,
                        value: QueuedAgentMessage(
                            id: "m3", seq: 5, enqueuedAt: "", text: "caught up", sender: .user))
                ]),
            error: nil)
        client.on(AgentQueueSyncRequest.self) { request in
            request.sync == nil ? initial : caughtUp
        }
        await store.activate(agentId: "a1")

        // prevSeq 4 ≠ our headSeq 2: the delta names a hole, so the store catches up.
        store.handle(
            messageType: "agent.queue.update",
            raw: updateData(
                prevSeq: 4, seq: 5,
                upserts: [versioned(itemJSON(id: "m3", seq: 5), seq: 5)]))

        #expect(await eventually { store.queue(for: "a1").items.map(\.id) == ["m1", "m2", "m3"] })
        let requests = client.requests(AgentQueueSyncRequest.self)
        #expect(requests.count == 2)
        #expect(requests.last?.sync?.afterSeq == 2)
        #expect(store.queue(for: "a1").headSeq == 5)
    }

    @Test func aNewEpochResyncsFromASnapshot() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(true))
        let first = snapshot([("m1", 1), ("m2", 2)], epoch: "e1")
        let second = snapshot([("m1", 1), ("m2", 2)], epoch: "e2")
        client.on(AgentQueueSyncRequest.self) { request in
            request.sync == nil ? first : second
        }
        await store.activate(agentId: "a1")

        store.handle(
            messageType: "agent.queue.update",
            raw: updateData(epoch: "e2", prevSeq: 2, seq: 3,
                            upserts: [versioned(itemJSON(id: "m9", seq: 3), seq: 3)]))

        #expect(await eventually { store.queue(for: "a1").epoch == "e2" })
        #expect(store.queue(for: "a1").items.map(\.id) == ["m1", "m2"])
    }

    @Test func reconnectResubscribesFromTheCursor() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(true))
        let response = snapshot([("m1", 1), ("m2", 2)])
        client.on(AgentQueueSyncRequest.self) { _ in response }
        await store.activate(agentId: "a1")
        await store.resubscribe()

        let requests = client.requests(AgentQueueSyncRequest.self)
        #expect(requests.count == 2)
        #expect(requests.first?.sync == nil)
        let cursor = try #require(requests.last?.sync)
        #expect(cursor.epoch == "e1")
        #expect(cursor.afterSeq == 2)
    }

    // MARK: Commands

    @Test func aConfirmedWithdrawalHidesTheRowAtOnce() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(true))
        let snapshotResponse = snapshot([("m1", 1), ("m2", 2)])
        client.on(AgentQueueSyncRequest.self) { _ in snapshotResponse }
        await store.activate(agentId: "a1")
        client.on(AgentQueueWithdrawRequest.self) { request in
            AgentQueueWithdrawRequest.Response(
                requestId: request.requestId, agentId: request.agentId,
                messageId: request.messageId, withdrawn: true,
                item: QueuedAgentMessage(
                    id: "m1", seq: 1, enqueuedAt: "", text: "withdrawn", sender: .user),
                reason: nil, error: nil)
        }

        let outcome = await store.withdraw(agentId: "a1", messageId: "m1")

        guard case .withdrawn(let item)? = outcome else {
            Issue.record("expected a confirmed withdrawal, got \(String(describing: outcome))")
            return
        }
        #expect(item?.id == "m1")
        #expect(store.queue(for: "a1").items.map(\.id) == ["m2"])
        #expect(!store.queue(for: "a1").busy.contains("m1"))
    }

    @Test func aDispatchingRowTakesNoCommand() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(true))
        let response = snapshot([("m1", 1)])
        client.on(AgentQueueSyncRequest.self) { _ in response }
        await store.activate(agentId: "a1")
        // A dispatching row arrives through an update whose value says so.
        store.handle(
            messageType: "agent.queue.update",
            raw: updateData(
                prevSeq: 1, seq: 2,
                upserts: [versioned(itemJSON(id: "m1", seq: 2, state: "dispatching"), seq: 2)]))

        let withdraw = await store.withdraw(agentId: "a1", messageId: "m1")
        let promote = await store.promote(
            agentId: "a1", messageId: "m1", activeTurnBehavior: "steer")

        #expect(withdraw == nil)
        #expect(promote == nil)
        #expect(client.requests(AgentQueueWithdrawRequest.self).isEmpty)
        #expect(client.requests(AgentQueuePromoteRequest.self).isEmpty)
    }

    @Test func aBusyRowTakesNoSecondCommand() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(true))
        let response = snapshot([("m1", 1)])
        client.on(AgentQueueSyncRequest.self) { _ in response }
        await store.activate(agentId: "a1")
        client.on(AgentQueueWithdrawRequest.self) { request in
            try await Task.sleep(for: .milliseconds(200))
            return AgentQueueWithdrawRequest.Response(
                requestId: request.requestId, agentId: request.agentId,
                messageId: request.messageId, withdrawn: true, item: nil, reason: nil, error: nil)
        }

        let first = Task { await store.withdraw(agentId: "a1", messageId: "m1") }
        try await Task.sleep(for: .milliseconds(50))

        #expect(store.queue(for: "a1").busy.contains("m1"))
        let second = await store.withdraw(agentId: "a1", messageId: "m1")
        #expect(second == nil)
        let firstResult = await first.value
        #expect(firstResult != nil)
        #expect(client.requests(AgentQueueWithdrawRequest.self).count == 1)
    }

    @Test func aPromotedRowAsksTheHostOnce() async throws {
        let client = FakeDaemonClient()
        let store = AgentQueueStore(client: client)
        store.serverInfoChanged(try serverInfo(true))
        let response = snapshot([("m1", 1)])
        client.on(AgentQueueSyncRequest.self) { _ in response }
        await store.activate(agentId: "a1")
        client.on(AgentQueuePromoteRequest.self) { request in
            AgentQueuePromoteRequest.Response(
                requestId: request.requestId, agentId: request.agentId,
                messageId: request.messageId, promoted: true, reason: nil, error: nil)
        }

        let outcome = await store.promote(
            agentId: "a1", messageId: "m1", activeTurnBehavior: "interrupt")

        #expect(outcome == .promoted)
        let request = try #require(client.requests(AgentQueuePromoteRequest.self).first)
        #expect(request.messageId == "m1")
        #expect(request.activeTurnBehavior == "interrupt")
    }
}
