import XCTest
@testable import Raconte

/// `LibraryScreenModel.discardUntouchedEntry`: the one permanent delete that is not asked
/// for by the owner, so the tests are mostly about what it refuses.
@MainActor
final class LibraryScreenModelDiscardTests: XCTestCase {

    private var containerRoot: URL!
    private var capturesRoot: URL { AppContainer.capturesRoot(containerRoot: containerRoot) }

    override func setUpWithError() throws {
        containerRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LibraryScreenModelDiscard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: capturesRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let containerRoot { try? FileManager.default.removeItem(at: containerRoot) }
    }

    private func model() -> LibraryScreenModel {
        LibraryScreenModel(capturesRoot: capturesRoot, journalsContainerRoot: containerRoot)
    }

    private func directory(_ captureID: String) -> URL {
        SegmentLayout.captureDirectory(capturesRoot: capturesRoot, captureID: captureID)
    }

    private func mint(_ model: LibraryScreenModel) async throws -> String {
        let minted = await model.createBlankEntry(journalID: nil)
        return try XCTUnwrap(minted)
    }

    // MARK: Discards

    func testDiscardRemovesAnUntouchedEntry() async throws {
        let model = model()
        let captureID = try await mint(model)
        XCTAssertNotNil(model.item(captureID), "fixture sanity: the entry is in the list")

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertTrue(discarded)
        XCTAssertNil(model.item(captureID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory(captureID).path))
        XCTAssertFalse(model.trashed.contains { $0.captureID == captureID },
                       "a discard leaves nothing in the Trash")
    }

    func testDiscardNotesTheSyncDelete() async throws {
        let model = model()
        let hooks = DeletionRecordingSyncHooks()
        model.attach(syncHooks: hooks)
        let captureID = try await mint(model)
        await hooks.reset() // the mint's own .entry change

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertTrue(discarded)
        let deleted = await hooks.deletedNames
        XCTAssertEqual(deleted, [.entry(captureID: captureID)])
    }

    // MARK: Refusals

    func testDiscardRefusesAnEntryWithAPhoto() async throws {
        let model = model()
        let captureID = try await mint(model)
        let png = try XCTUnwrap(Self.onePixelPNG)
        let added = await model.addImage(captureID, data: png, sourceUTType: nil)
        XCTAssertTrue(added, "fixture sanity")

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertFalse(discarded)
        XCTAssertNotNil(model.item(captureID))
        XCTAssertFalse(model.trashed.contains { $0.captureID == captureID })
        let images = await model.images(for: captureID)
        XCTAssertEqual(images.count, 1, "the photo is still there")
    }

    func testDiscardRefusesAnEntryWithAnOpenDraft() async throws {
        let model = model()
        let captureID = try await mint(model)
        try await model.writeDraft(captureID: captureID, text: "words",
                                   now: Date(timeIntervalSince1970: 1_800_000_000), structured: false)

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertFalse(discarded)
        XCTAssertNotNil(model.item(captureID))
        XCTAssertFalse(model.trashed.contains { $0.captureID == captureID })
        let draft = await model.openDraft(for: captureID)
        XCTAssertNotNil(draft, "the draft is still readable")
    }

    func testDiscardRefusesAnEntryWithARevision() async throws {
        let model = model()
        let captureID = try await mint(model)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try await model.writeDraft(captureID: captureID, text: "words", now: now, structured: false)
        let revisionID = try await model.closeDraft(captureID: captureID, reason: .sessionEnd,
                                                    now: now.addingTimeInterval(5))
        XCTAssertNotNil(revisionID, "fixture sanity: the draft became a revision")
        let snapshot = await model.chainSnapshot(for: captureID)
        XCTAssertNil(snapshot.openDraft, "fixture sanity: no draft is left, only the revision")

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertFalse(discarded)
        XCTAssertNotNil(model.item(captureID))
        XCTAssertFalse(model.trashed.contains { $0.captureID == captureID })
        let after = await model.chainSnapshot(for: captureID)
        XCTAssertEqual(after.currentRevisionID, revisionID)
    }

    /// A finalized blank entry that has since gained raw audio frames: the shape an entry
    /// takes when something is recorded into it. The manifest still reads "no frames", so
    /// only the audio guard can notice.
    func testDiscardRefusesAnEntryWithAudio() async throws {
        let model = model()
        let captureID = try await mint(model)
        let segments = SegmentLayout.segmentsDirectory(captureDirectory: directory(captureID))
        try FileManager.default.createDirectory(at: segments, withIntermediateDirectories: true)
        try Data(count: 48_000 * 4).write(to: SegmentLayout.pcmURL(segmentsDirectory: segments, index: 0))
        await model.rescan()
        XCTAssertEqual(model.item(captureID)?.hasAudio, true, "fixture sanity: the row has audio")

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertFalse(discarded)
        XCTAssertNotNil(model.item(captureID))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: SegmentLayout.pcmURL(segmentsDirectory: segments, index: 0).path))
    }

    func testDiscardRefusesATrashedEntry() async throws {
        let model = model()
        let captureID = try await mint(model)
        let trashedNow = await model.trashEntry(captureID)
        XCTAssertTrue(trashedNow, "fixture sanity")

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertFalse(discarded)
        XCTAssertTrue(model.trashed.contains { $0.captureID == captureID },
                      "it stays in the Trash for its owner to restore or delete")
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory(captureID).path))
    }

    /// A sidecar that does not read is not "not trashed": the method cannot tell what the
    /// entry is, so it keeps it. Pins the behaviour, not one guard: removing this method's
    /// own sidecar guards still passes, because the trash stamp and the staging re-read
    /// refuse an undecodable sidecar too.
    func testDiscardRefusesAnEntryWhoseSidecarIsUnreadable() async throws {
        let model = model()
        let captureID = try await mint(model)
        let sidecar = SegmentLayout.entryMetadataURL(captureDirectory: directory(captureID))
        try Data("not json".utf8).write(to: sidecar)

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertFalse(discarded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory(captureID).path))
        XCTAssertEqual(try Data(contentsOf: sidecar), Data("not json".utf8), "the sidecar is untouched")
    }

    // MARK: Failure and concurrency

    /// The stage fails (a file where `trash-pending/` must be a directory), after the trash
    /// stamp has landed. The entry must come back out of the Trash: a failed discard that
    /// left a row there would show the owner an entry he never trashed.
    func testDiscardThatFailsToStageLeavesNothingInTheTrash() async throws {
        let model = model()
        let captureID = try await mint(model)
        let stagingRoot = AppContainer.trashPendingRoot(containerRoot: containerRoot)
        try Data("in the way".utf8).write(to: stagingRoot)

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertFalse(discarded)
        XCTAssertFalse(model.trashed.contains { $0.captureID == captureID })
        XCTAssertNotNil(model.item(captureID))
        let stored = try EntryMetadataStore.read(
            url: SegmentLayout.entryMetadataURL(captureDirectory: directory(captureID)))
        XCTAssertNil(stored.trashedAt, "the stamp was undone")
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory(captureID).path))
    }

    /// The next screen discards from two places at once. Both calls must answer for the
    /// entry as it is afterwards: gone.
    func testConcurrentDiscardsOfOneEntryBothReturnTrue() async throws {
        let model = model()
        let first = try await mint(model)
        let second = try await mint(model)

        async let a = model.discardUntouchedEntry(first)
        async let b = model.discardUntouchedEntry(first)
        let (resultA, resultB) = await (a, b)

        XCTAssertTrue(resultA)
        XCTAssertTrue(resultB)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory(first).path))
        XCTAssertFalse(model.trashed.contains { $0.captureID == first })
        XCTAssertNotNil(model.item(second))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory(second).path))
    }

    /// Content that lands after the first check and before the rename: a photo added right
    /// after the trash stamp (`ImageStore.addImage` has no trashed guard). The second check
    /// sees it, the entry is restored and kept, the photo survives.
    func testDiscardKeepsAnEntryThatGainsAPhotoAfterTheTrashStamp() async throws {
        let model = model()
        let captureID = try await mint(model)
        let png = try XCTUnwrap(Self.onePixelPNG)
        model.afterDiscardStampForTesting = {
            _ = await model.addImage(captureID, data: png, sourceUTType: nil)
        }

        let discarded = await model.discardUntouchedEntry(captureID)

        XCTAssertFalse(discarded)
        XCTAssertNotNil(model.item(captureID))
        XCTAssertFalse(model.trashed.contains { $0.captureID == captureID }, "restored, not left trashed")
        let images = await model.images(for: captureID)
        XCTAssertEqual(images.count, 1, "the photo is still there")
        let stored = try EntryMetadataStore.read(
            url: SegmentLayout.entryMetadataURL(captureDirectory: directory(captureID)))
        XCTAssertNil(stored.trashedAt)
    }

    // MARK: Gone

    func testDiscardIsIdempotent() async throws {
        let model = model()
        let first = try await mint(model)
        let second = try await mint(model)

        let once = await model.discardUntouchedEntry(first)
        let twice = await model.discardUntouchedEntry(first)

        XCTAssertTrue(once)
        XCTAssertTrue(twice, "an entry already gone is gone")
        XCTAssertNotNil(model.item(second), "the other entry is untouched")
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory(second).path))
    }

    func testDiscardOfAnUnknownIDReturnsTrueAndTouchesNothing() async throws {
        let model = model()
        let kept = try await mint(model)
        let before = model.allEntries.count

        let discarded = await model.discardUntouchedEntry(ULID.make())

        XCTAssertTrue(discarded)
        XCTAssertEqual(model.allEntries.count, before)
        XCTAssertNotNil(model.item(kept))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory(kept).path))
    }

    /// A minimal valid 1x1 PNG, so `ImageStore.addImage`'s ImageIO decode succeeds.
    private static let onePixelPNG: Data? = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
}
