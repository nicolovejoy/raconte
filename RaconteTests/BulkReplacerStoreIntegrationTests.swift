import XCTest
@testable import Raconte

/// `BulkReplacer` over a real `TranscriptRevisionStore` in a temp captures root. Every
/// assertion reads the chain back from disk, never what the adapter was handed.
@MainActor
final class BulkReplacerStoreIntegrationTests: XCTestCase {

    private var containerRoot: URL!
    private var capturesRoot: URL { AppContainer.capturesRoot(containerRoot: containerRoot) }
    private let captureID = ULID.make()
    private let baseTime = Date(timeIntervalSince1970: 1_700_000_000)

    private var captureDirectory: URL {
        SegmentLayout.captureDirectory(capturesRoot: capturesRoot, captureID: captureID)
    }

    override func setUpWithError() throws {
        containerRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("RaconteBulkReplace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: captureDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: containerRoot)
    }

    func testBulkReplaceMintsOneRevertibleUserEdit() async throws {
        let store = TranscriptRevisionStore(capturesRoot: capturesRoot, deviceIDProvider: { "test-device" })
        let machineID = ULID.make(now: baseTime)
        try await store.append(
            TranscriptRevision(id: machineID, source: .machineLive, createdAt: baseTime,
                               spans: [TranscriptSpan(text: "Elen came. Elen left.", anchor: .none)]),
            captureID: captureID)

        let adapter = RevisionStoreEditorAdapter(store: store, capturesRoot: capturesRoot)
        let before = await adapter.chainSnapshot(for: captureID)
        XCTAssertEqual(before.currentText, "Elen came. Elen left.")
        let revisionCountBefore = try XCTUnwrap(
            TranscriptRevisionStore.loadChain(captureDirectory: captureDirectory)).revisions.count

        let hits = ReplacementFinder.hits(in: before.currentText, find: "Elen", replacement: "Ellen")
        XCTAssertEqual(hits.count, 2)
        let entry = EntryReplacement(captureID: captureID, revisionID: try XCTUnwrap(before.currentRevisionID),
                                     text: before.currentText, hits: hits)

        let results = await BulkReplacer.apply([entry], replacement: "Ellen", store: adapter,
                                               now: { self.baseTime.addingTimeInterval(100) })
        XCTAssertEqual(results, [ReplaceResult(captureID: captureID, outcome: .replaced(count: 2))])

        let chain = try XCTUnwrap(TranscriptRevisionStore.loadChain(captureDirectory: captureDirectory))
        XCTAssertEqual(chain.revisions.count, revisionCountBefore + 1)
        let current = try XCTUnwrap(TranscriptChain.current(chain.revisions))
        XCTAssertEqual(TranscriptChain.plainText(current), "Ellen came. Ellen left.")
        XCTAssertEqual(current.source, .userEdit)
        XCTAssertEqual(current.closedBy, .bulkReplace)
        XCTAssertEqual(current.parentID, machineID)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: SegmentLayout.transcriptDraftURL(captureDirectory: captureDirectory).path))

        try await store.revert(captureID: captureID, toRevisionID: machineID,
                               now: baseTime.addingTimeInterval(200))
        let reverted = try XCTUnwrap(TranscriptRevisionStore.loadChain(captureDirectory: captureDirectory))
        let revertedCurrent = try XCTUnwrap(TranscriptChain.current(reverted.revisions))
        XCTAssertEqual(TranscriptChain.plainText(revertedCurrent), "Elen came. Elen left.")
    }

    // MARK: - The store's own guard (check and write in one step)

    private var draftURL: URL { SegmentLayout.transcriptDraftURL(captureDirectory: captureDirectory) }

    private func revisionCount() throws -> Int {
        try XCTUnwrap(TranscriptRevisionStore.loadChain(captureDirectory: captureDirectory)).revisions.count
    }

    /// A store holding one machine revision, "Elen came. Elen left.", minted at `baseTime`.
    private func storeWithMachineRevision() async throws -> (TranscriptRevisionStore, String) {
        let store = TranscriptRevisionStore(capturesRoot: capturesRoot, deviceIDProvider: { "test-device" })
        let machineID = ULID.make(now: baseTime)
        try await store.append(
            TranscriptRevision(id: machineID, source: .machineLive, createdAt: baseTime,
                               spans: [TranscriptSpan(text: "Elen came. Elen left.", anchor: .none)]),
            captureID: captureID)
        return (store, machineID)
    }

    /// A revision lands after the preview (an inbound sync). BulkReplacer's own pre-check is
    /// blinded by an adapter that keeps answering the preview's snapshot, so only the store's
    /// guard can stop the write. Nothing is minted and no draft is left.
    func testRevisionLandedAfterPreviewIsRefusedByTheStore() async throws {
        let (store, machineID) = try await storeWithMachineRevision()
        let adapter = RevisionStoreEditorAdapter(store: store, capturesRoot: capturesRoot)
        let preview = await adapter.chainSnapshot(for: captureID)
        XCTAssertEqual(preview.currentRevisionID, machineID)
        let hits = ReplacementFinder.hits(in: preview.currentText, find: "Elen", replacement: "Ellen")

        let syncedAt = baseTime.addingTimeInterval(10)
        let syncedID = ULID.make(now: syncedAt)
        let syncedText = "Elen came. Elen left. Written on the other device."
        try await store.append(
            TranscriptRevision(id: syncedID, source: .userEdit, createdAt: syncedAt,
                               spans: [TranscriptSpan(text: syncedText, anchor: .none)],
                               parentID: machineID, deviceID: "other-device"),
            captureID: captureID)
        let countAfterSync = try revisionCount()

        // The guard itself, called directly with the stale id.
        do {
            try await store.writeDraft(captureID: captureID, text: "Ellen came. Ellen left.",
                                       now: baseTime.addingTimeInterval(20), expectedParentID: machineID)
            XCTFail("a write against a stale revision was accepted")
        } catch {
            XCTAssertEqual(error as? TranscriptRevisionStoreError,
                           .currentRevisionChanged(expected: machineID, found: syncedID))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path))

        // Through BulkReplacer, whose pre-check sees only the stale preview.
        adapter.frozenSnapshots[captureID] = preview
        let entry = EntryReplacement(captureID: captureID, revisionID: machineID,
                                     text: preview.currentText, hits: hits)
        let results = await BulkReplacer.apply([entry], replacement: "Ellen", store: adapter,
                                               now: { self.baseTime.addingTimeInterval(30) })

        XCTAssertEqual(results, [ReplaceResult(captureID: captureID, outcome: .skippedChanged)])
        XCTAssertEqual(try revisionCount(), countAfterSync)
        let chain = try XCTUnwrap(TranscriptRevisionStore.loadChain(captureDirectory: captureDirectory))
        let current = try XCTUnwrap(TranscriptChain.current(chain.revisions))
        XCTAssertEqual(current.id, syncedID)
        XCTAssertEqual(TranscriptChain.plainText(current), syncedText)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path))
    }

    /// The editor's draft is on disk, unsaved. The adapter hides it and answers the preview's
    /// snapshot, so only the store's guard can stop the write. The draft stays byte-identical.
    func testExistingDraftStaysByteIdenticalAndIsSkipped() async throws {
        let (store, machineID) = try await storeWithMachineRevision()
        let adapter = RevisionStoreEditorAdapter(store: store, capturesRoot: capturesRoot)
        let preview = await adapter.chainSnapshot(for: captureID)
        let hits = ReplacementFinder.hits(in: preview.currentText, find: "Elen", replacement: "Ellen")

        // The editor's own, unguarded write.
        try await store.writeDraft(captureID: captureID, text: "Elen came. Elen left. Half typed",
                                   now: baseTime.addingTimeInterval(10))
        let draftBytes = try Data(contentsOf: draftURL)
        let countBefore = try revisionCount()

        do {
            try await store.writeDraft(captureID: captureID, text: "Ellen came. Ellen left.",
                                       now: baseTime.addingTimeInterval(20), expectedParentID: machineID)
            XCTFail("a guarded write over an open draft was accepted")
        } catch {
            XCTAssertEqual(error as? TranscriptRevisionStoreError, .draftInProgress)
        }
        XCTAssertEqual(try Data(contentsOf: draftURL), draftBytes)

        adapter.frozenSnapshots[captureID] = preview
        adapter.hidesDraft = true
        let entry = EntryReplacement(captureID: captureID, revisionID: machineID,
                                     text: preview.currentText, hits: hits)
        let results = await BulkReplacer.apply([entry], replacement: "Ellen", store: adapter,
                                               now: { self.baseTime.addingTimeInterval(30) })

        XCTAssertEqual(results, [ReplaceResult(captureID: captureID, outcome: .skippedBeingEdited)])
        XCTAssertEqual(try Data(contentsOf: draftURL), draftBytes)
        XCTAssertEqual(try revisionCount(), countBefore)
    }
}

/// Test-local `BulkReplaceStore` over a real `TranscriptRevisionStore`, reading the way
/// `LibraryScreenModel` does. `frozenSnapshots` and `hidesDraft` let a test blind
/// BulkReplacer's pre-check so the store's own guard is what is exercised.
private final class RevisionStoreEditorAdapter: BulkReplaceStore {
    let store: TranscriptRevisionStore
    let capturesRoot: URL
    /// Answered in place of a fresh read, by capture id.
    var frozenSnapshots: [String: EntryChainSnapshot] = [:]
    /// When true, `openDraft` answers nil whatever is on disk.
    var hidesDraft = false

    init(store: TranscriptRevisionStore, capturesRoot: URL) {
        self.store = store
        self.capturesRoot = capturesRoot
    }

    private func directory(_ captureID: String) -> URL {
        SegmentLayout.captureDirectory(capturesRoot: capturesRoot, captureID: captureID)
    }

    func chainSnapshot(for captureID: String) async -> EntryChainSnapshot {
        frozenSnapshots[captureID] ?? EntryChainSnapshot.build(captureDirectory: directory(captureID))
    }

    func machineTranscript(for captureID: String) async -> String? { nil }

    func openDraft(for captureID: String) async -> TranscriptDraft? {
        hidesDraft ? nil : TranscriptRevisionStore.readDraft(captureDirectory: directory(captureID))
    }

    func editorSeedText(for captureID: String) async -> String? {
        await chainSnapshot(for: captureID).currentText
    }

    func writeDraft(captureID: String, text: String, now: Date, structured: Bool) async throws {
        try await store.writeDraft(captureID: captureID, text: text, now: now, structured: structured)
    }

    func writeDraft(captureID: String, text: String, now: Date, expectedParentID: String) async throws {
        try await store.writeDraft(captureID: captureID, text: text, now: now, expectedParentID: expectedParentID)
    }

    @discardableResult
    func closeDraft(captureID: String, reason: DraftCloseReason, now: Date) async throws -> String? {
        try await store.closeDraft(captureID: captureID, reason: reason, now: now)
    }
}
