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
}

/// Test-local `TranscriptEditorStore` over a real `TranscriptRevisionStore`, reading the
/// way `LibraryScreenModel` does.
private final class RevisionStoreEditorAdapter: TranscriptEditorStore {
    let store: TranscriptRevisionStore
    let capturesRoot: URL

    init(store: TranscriptRevisionStore, capturesRoot: URL) {
        self.store = store
        self.capturesRoot = capturesRoot
    }

    private func directory(_ captureID: String) -> URL {
        SegmentLayout.captureDirectory(capturesRoot: capturesRoot, captureID: captureID)
    }

    func chainSnapshot(for captureID: String) async -> EntryChainSnapshot {
        EntryChainSnapshot.build(captureDirectory: directory(captureID))
    }

    func machineTranscript(for captureID: String) async -> String? { nil }

    func openDraft(for captureID: String) async -> TranscriptDraft? {
        TranscriptRevisionStore.readDraft(captureDirectory: directory(captureID))
    }

    func writeDraft(captureID: String, text: String, now: Date) async throws {
        try await store.writeDraft(captureID: captureID, text: text, now: now)
    }

    @discardableResult
    func closeDraft(captureID: String, reason: DraftCloseReason, now: Date) async throws -> String? {
        try await store.closeDraft(captureID: captureID, reason: reason, now: now)
    }
}
