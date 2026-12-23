import XCTest
@testable import Raconte

/// `BulkReplacer.apply` against a recording fake. Every test carries two entries, so
/// "the loop carries on past this one" is exercised every time.
@MainActor
final class BulkReplacerTests: XCTestCase {

    private let firstID = ULID.make()
    private let secondID = ULID.make()
    private let previewRevisionID = ULID.make()
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private let text = "Elen came. Elen left."
    private let expected = "Ellen came. Ellen left."

    private func entry(_ captureID: String, hits: [ReplacementHit]? = nil) -> EntryReplacement {
        EntryReplacement(captureID: captureID, revisionID: previewRevisionID, text: text,
                         hits: hits ?? ReplacementFinder.hits(in: text, find: "Elen", replacement: "Ellen"))
    }

    private func snapshot(revisionID: String, editability: EntryChainSnapshot.Editability = .editable,
                          draft: TranscriptDraft? = nil) -> EntryChainSnapshot {
        EntryChainSnapshot(editability: editability, currentRevisionID: revisionID, currentText: text,
                           currentSource: .machineLive, revisionCount: 1, isForked: false, openDraft: draft,
                           detachedMachineRevisions: [], orderedChain: [], chainByteSize: 0)
    }

    private func fakeStore() -> BulkReplaceFakeStore {
        let store = BulkReplaceFakeStore()
        store.snapshots[firstID] = snapshot(revisionID: previewRevisionID)
        store.snapshots[secondID] = snapshot(revisionID: previewRevisionID)
        return store
    }

    private func run(_ store: BulkReplaceFakeStore, _ entries: [EntryReplacement]) async -> [ReplaceResult] {
        await BulkReplacer.apply(entries, replacement: "Ellen", store: store, now: { self.now })
    }

    func testReplacesAndClosesWithBulkReplaceReason() async {
        let store = fakeStore()
        let results = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(results, [ReplaceResult(captureID: firstID, outcome: .replaced(count: 2)),
                                 ReplaceResult(captureID: secondID, outcome: .replaced(count: 2))])
        XCTAssertEqual(store.writeCalls, [.write(firstID, expected), .close(firstID, .bulkReplace),
                                          .write(secondID, expected), .close(secondID, .bulkReplace)])
    }

    func testChangedSincePreviewIsSkippedAndNotWritten() async {
        let store = fakeStore()
        store.snapshots[firstID] = snapshot(revisionID: ULID.make())
        let results = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(results, [ReplaceResult(captureID: firstID, outcome: .skippedChanged),
                                 ReplaceResult(captureID: secondID, outcome: .replaced(count: 2))])
        XCTAssertEqual(store.writeCalls, [.write(secondID, expected), .close(secondID, .bulkReplace)])
    }

    func testOpenDraftIsSkippedAndNotWritten() async {
        let store = fakeStore()
        store.drafts[firstID] = TranscriptDraft(captureID: firstID, parentID: previewRevisionID,
                                                openedAt: now, lastWriteAt: now, text: "Elen came.")
        let results = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(results, [ReplaceResult(captureID: firstID, outcome: .skippedBeingEdited),
                                 ReplaceResult(captureID: secondID, outcome: .replaced(count: 2))])
        XCTAssertEqual(store.writeCalls, [.write(secondID, expected), .close(secondID, .bulkReplace)])
    }

    /// The snapshot's own `openDraft` is the other way an open draft is seen; either one skips.
    func testOpenDraftInSnapshotIsSkippedAndNotWritten() async {
        let store = fakeStore()
        let draft = TranscriptDraft(captureID: firstID, parentID: previewRevisionID,
                                    openedAt: now, lastWriteAt: now, text: "Elen came.")
        store.snapshots[firstID] = snapshot(revisionID: previewRevisionID, draft: draft)
        let results = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(results.map(\.outcome), [.skippedBeingEdited, .replaced(count: 2)])
        XCTAssertEqual(store.writeCalls, [.write(secondID, expected), .close(secondID, .bulkReplace)])
    }

    func testReadOnlyIsSkipped() async {
        let store = fakeStore()
        store.snapshots[firstID] = snapshot(revisionID: previewRevisionID, editability: .readOnlyTrashed)
        let results = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(results, [ReplaceResult(captureID: firstID, outcome: .skippedReadOnly),
                                 ReplaceResult(captureID: secondID, outcome: .replaced(count: 2))])
        XCTAssertEqual(store.writeCalls, [.write(secondID, expected), .close(secondID, .bulkReplace)])
    }

    func testWriteFailureIsReportedAndLoopContinues() async {
        let store = fakeStore()
        store.writeErrors[firstID] = BulkReplaceFakeError(message: "Disk full.")
        let results = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(results, [ReplaceResult(captureID: firstID, outcome: .failed("Disk full.")),
                                 ReplaceResult(captureID: secondID, outcome: .replaced(count: 2))])
        XCTAssertEqual(store.writeCalls, [.write(firstID, expected),
                                          .write(secondID, expected), .close(secondID, .bulkReplace)])
    }

    func testCloseFailureIsReportedAndLoopContinues() async {
        let store = fakeStore()
        store.closeErrors[firstID] = BulkReplaceFakeError(message: "Close refused.")
        let results = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(results.map(\.outcome), [.failed("Close refused."), .replaced(count: 2)])
    }

    func testEntryWithNoHitsIsLeftOut() async {
        let store = fakeStore()
        let results = await run(store, [entry(firstID, hits: []), entry(secondID)])

        XCTAssertEqual(results, [ReplaceResult(captureID: secondID, outcome: .replaced(count: 2))])
        XCTAssertEqual(store.writeCalls, [.write(secondID, expected), .close(secondID, .bulkReplace)])
    }

    /// The write is the guarded one, carrying the revision the text was previewed from.
    func testWriteIsGuardedByThePreviewedRevision() async {
        let store = fakeStore()
        _ = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(store.expectedParents, [firstID: previewRevisionID, secondID: previewRevisionID])
        XCTAssertEqual(store.unguardedWrites, 0)
    }

    /// Something landed after the snapshot: the store's own check refuses, nothing is closed.
    func testStoreRefusalForAChangedRevisionIsSkippedChanged() async {
        let store = fakeStore()
        store.writeErrors[firstID] = TranscriptRevisionStoreError.currentRevisionChanged(
            expected: previewRevisionID, found: ULID.make())
        let results = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(results.map(\.outcome), [.skippedChanged, .replaced(count: 2)])
        XCTAssertEqual(store.writeCalls, [.write(firstID, expected),
                                          .write(secondID, expected), .close(secondID, .bulkReplace)])
    }

    func testStoreRefusalForAnOpenDraftIsSkippedBeingEdited() async {
        let store = fakeStore()
        store.writeErrors[firstID] = TranscriptRevisionStoreError.draftInProgress
        let results = await run(store, [entry(firstID), entry(secondID)])

        XCTAssertEqual(results.map(\.outcome), [.skippedBeingEdited, .replaced(count: 2)])
        XCTAssertEqual(store.writeCalls, [.write(firstID, expected),
                                          .write(secondID, expected), .close(secondID, .bulkReplace)])
    }

    /// Only the given hits change: one of two given leaves the other occurrence alone.
    func testOnlyGivenHitsAreReplaced() async {
        let store = fakeStore()
        let all = ReplacementFinder.hits(in: text, find: "Elen", replacement: "Ellen")
        let results = await run(store, [entry(firstID, hits: [all[1]]), entry(secondID)])

        XCTAssertEqual(results.map(\.outcome), [.replaced(count: 1), .replaced(count: 2)])
        XCTAssertEqual(store.writeCalls.first, .write(firstID, "Elen came. Ellen left."))
    }
}

struct BulkReplaceFakeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Answers per capture id; records every write-side call in order.
final class BulkReplaceFakeStore: BulkReplaceStore {
    enum Call: Equatable {
        case write(String, String)
        case close(String, DraftCloseReason)
    }

    var snapshots: [String: EntryChainSnapshot] = [:]
    var drafts: [String: TranscriptDraft] = [:]
    var writeErrors: [String: any Error] = [:]
    var closeErrors: [String: any Error] = [:]
    private(set) var writeCalls: [Call] = []

    func chainSnapshot(for captureID: String) async -> EntryChainSnapshot {
        snapshots[captureID]!
    }

    func machineTranscript(for captureID: String) async -> String? { nil }

    func openDraft(for captureID: String) async -> TranscriptDraft? { drafts[captureID] }

    /// The editor's unguarded write. Bulk replace must never call it.
    private(set) var unguardedWrites = 0
    /// The `expectedParentID` each guarded write carried, by capture id.
    private(set) var expectedParents: [String: String] = [:]

    func editorSeedText(for captureID: String) async -> String? { snapshots[captureID]!.currentText }

    func writeDraft(captureID: String, text: String, now: Date, structured: Bool) async throws {
        unguardedWrites += 1
    }

    func writeDraft(captureID: String, text: String, now: Date, expectedParentID: String) async throws {
        writeCalls.append(.write(captureID, text))
        expectedParents[captureID] = expectedParentID
        if let error = writeErrors[captureID] { throw error }
    }

    @discardableResult
    func closeDraft(captureID: String, reason: DraftCloseReason, now: Date) async throws -> String? {
        writeCalls.append(.close(captureID, reason))
        if let error = closeErrors[captureID] { throw error }
        return ULID.make()
    }
}
