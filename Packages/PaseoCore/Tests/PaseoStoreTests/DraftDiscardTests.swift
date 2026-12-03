import Foundation
import Testing

@testable import PaseoStore

/// dc66f296da: a New Agent draft is finalised when discarded, and orphaned drafts are swept
/// once at launch instead of lingering active forever.
@Suite @MainActor
struct DraftDiscardTests {
    private func record(_ lifecycle: DraftRecord.Lifecycle, text: String = "x") -> DraftRecord {
        DraftRecord(
            input: DraftInput(text: text), lifecycle: lifecycle, updatedAt: 1_000, version: 1)
    }

    @Test func abandonEmptiesTheRecordAndPruneDropsItAfterTheTTL() {
        let store = DraftStore(fileURL: nil)
        let key = DraftKey.draft("d1")
        store.editText("hello", for: key)

        store.abandon(key)

        #expect(store.record(for: key)?.lifecycle == .abandoned)
        #expect(store.record(for: key)?.input.hasContent == false)
        #expect(store.input(for: key) == nil)

        #expect(store.pruneFinalized(now: Date.now.addingTimeInterval(6 * 60)))
        #expect(store.record(for: key) == nil)
    }

    @Test func abandonLeavesASentDraftAlone() {
        let store = DraftStore(fileURL: nil)
        let key = DraftKey.draft("d1")
        store.editText("hello", for: key)
        store.markSent(key)
        let sent = store.record(for: key)

        store.abandon(key)

        #expect(store.record(for: key) == sent)
        #expect(store.record(for: key)?.lifecycle == .sent)
    }

    @Test func discardingTheSessionAbandonsItsRecord() {
        let store = DraftStore(fileURL: nil)
        let draft = DraftSession(workspaceId: "ws", cwd: "/tmp", draftId: "d1", drafts: store)
        draft.text = "typed text"

        draft.discard()

        #expect(store.record(for: draft.key)?.lifecycle == .abandoned)
        #expect(store.record(for: draft.key)?.input.hasContent == false)
    }

    // MARK: Launch sweep

    @Test func orphanedKeysKeepsActiveReferencedDraftsOnly() {
        let keep = DraftKey.draft("keep")
        let orphan = DraftKey.draft("orphan")
        let records: [String: DraftRecord] = [
            keep: record(.active),
            orphan: record(.active),
            DraftKey.draft("sent"): record(.sent),
            DraftKey.draft("abandoned"): record(.abandoned),
            DraftKey.agent("a1"): record(.active),
        ]

        let keys = DraftSweep.orphanedKeys(records: records, referencedDraftIds: ["keep"])

        #expect(keys == [orphan])
    }

    @Test func anActiveDraftWithNoSavedReferenceIsOrphaned() {
        let keys = DraftSweep.orphanedKeys(
            records: [DraftKey.draft("d1"): record(.active)], referencedDraftIds: [])
        #expect(keys == [DraftKey.draft("d1")])
    }

    @Test func theSweepRunsOnceAndKeepsTheReferencedDraft() {
        let suite = "paseo.tests.draft-sweep.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DraftStore(fileURL: nil)
        let keep = DraftKey.draft("keep")
        let orphan = DraftKey.draft("orphan")
        store.editText("kept", for: keep)
        store.editText("lost", for: orphan)

        let removed = store.sweepOrphanedDrafts(
            referencedDraftIds: Set(["keep"]), defaults: defaults)

        #expect(removed == [orphan])
        #expect(store.record(for: orphan)?.lifecycle == .abandoned)
        #expect(store.record(for: keep)?.lifecycle == .active)

        // Already swept: a later launch leaves even an unreferenced draft alone.
        #expect(
            store.sweepOrphanedDrafts(referencedDraftIds: Set<String>(), defaults: defaults).isEmpty)
        #expect(store.record(for: keep)?.lifecycle == .active)
    }
}
