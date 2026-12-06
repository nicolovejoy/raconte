import XCTest
@testable import Raconte

/// `ReplaceScreenModel` over a fake library and a real `CorrectionsStore` in a temp
/// directory. Four entries, in library order: `a` and `b` editable with the misspelling,
/// `d` editable without it, `c` read-only with it. Ids are minted a, b, c, d, so library
/// order (a, d, c, b) is not id order.
@MainActor
final class ReplaceScreenModelTests: XCTestCase {

    private let a = ULID.make()
    private let b = ULID.make()
    private let c = ULID.make()
    private let d = ULID.make()

    private let textA = "Elen came. Elen left."
    private let textB = "I met Elen."
    private let textC = "Elen again."
    private let textD = "Nothing here."

    private let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("RaconteReplaceModel-\(UUID().uuidString)", isDirectory: true)
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var correctionsURL: URL { AppContainer.correctionsURL(containerRoot: dir) }

    private func makeLibrary() -> ReplaceLibraryFake {
        let library = ReplaceLibraryFake()
        let capturedAt = Date(timeIntervalSince1970: 1_700_000_000)
        library.replaceableEntries = [a, d, c, b].map { EntryListItem(captureID: $0, capturedAt: capturedAt) }
        library.put(a, text: textA)
        library.put(b, text: textB)
        library.put(c, text: textC, editability: .readOnlyMetadataUnreadable("Did not decode."))
        library.put(d, text: textD)
        return library
    }

    private func makeModel(_ library: ReplaceLibraryFake, store: CorrectionsStore? = nil) -> ReplaceScreenModel {
        ReplaceScreenModel(library: library, corrections: store ?? CorrectionsStore(fileURL: correctionsURL),
                           clock: { [unowned self] in self.now })
    }

    private func previewed(_ library: ReplaceLibraryFake, find: String = "Elen",
                           replacement: String = "Ellen") async -> ReplaceScreenModel {
        let model = makeModel(library)
        model.find = find
        model.replacement = replacement
        await model.preview()
        return model
    }

    func testPreviewListsOnlyEntriesWithHitsInLibraryOrder() async {
        let model = await previewed(makeLibrary())

        XCTAssertEqual(model.phase, .previewing)
        XCTAssertEqual(model.previews.map(\.id), [a, c, b])
        XCTAssertEqual(model.previews.map(\.hits.count), [2, 1, 1])
        XCTAssertEqual(model.previews.map(\.blocked), [nil, .skippedReadOnly, nil])
        XCTAssertEqual(model.previews.map(\.text), [textA, textC, textB])
        XCTAssertTrue(model.canReplace)
    }

    func testUntickingAHitLowersCountsAndIsNotReplaced() async {
        let library = makeLibrary()
        let model = await previewed(library)
        XCTAssertEqual(model.tickedHitCount, 3, "the read-only entry's hit is not counted")
        XCTAssertEqual(model.tickedEntryCount, 2)

        model.setTicked(false, hit: 0, in: a)
        XCTAssertEqual(model.tickedHitCount, 2)
        XCTAssertEqual(model.tickedEntryCount, 2)

        await model.replace()

        XCTAssertEqual(library.written, [a: "Elen came. Ellen left.", b: "I met Ellen."])
    }

    func testEditingFindAfterPreviewClearsIt() async {
        let model = await previewed(makeLibrary())
        XCTAssertFalse(model.previews.isEmpty)

        model.find = "Elenn"

        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(model.previews, [])
        XCTAssertFalse(model.canReplace)
    }

    func testReplaceRemembersCorrectionWhenOn() async {
        let model = await previewed(makeLibrary())
        XCTAssertTrue(model.remember)
        now = now.addingTimeInterval(30.5)

        await model.replace()

        XCTAssertEqual(model.corrections.count, 1)
        let stored = await CorrectionsStore(fileURL: correctionsURL).all()
        XCTAssertEqual(stored, model.corrections, "what the screen shows is what a later read sees")
        XCTAssertEqual(stored.first?.find, "Elen")
        XCTAssertEqual(stored.first?.replacement, "Ellen")
        XCTAssertEqual(stored.first?.lastAppliedAt, Date(timeIntervalSince1970: 1_800_000_030))
    }

    func testReplaceDoesNotRememberWhenOff() async {
        let library = makeLibrary()
        let model = await previewed(library)
        model.remember = false

        await model.replace()

        XCTAssertEqual(library.written.count, 2, "the replace itself ran")
        XCTAssertEqual(model.corrections, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: correctionsURL.path))
    }

    func testReplaceWithNothingReplacedRemembersNothing() async {
        let library = makeLibrary()
        let model = await previewed(library)
        library.put(a, text: "Elen came back.")
        library.put(b, text: "I met Elen twice.")

        await model.replace()

        XCTAssertEqual(model.phase, .done(ReplaceScreenModel.Summary(
            replacedHits: 0, replacedEntries: 0,
            skipped: [ReplaceResult(captureID: a, outcome: .skippedChanged),
                      ReplaceResult(captureID: b, outcome: .skippedChanged)])))
        XCTAssertEqual(model.corrections, [])
        XCTAssertEqual(library.written, [:])
        XCTAssertFalse(FileManager.default.fileExists(atPath: correctionsURL.path))
    }

    func testPendingCountsPerCorrection() async throws {
        let library = makeLibrary()
        let store = CorrectionsStore(fileURL: correctionsURL)
        let elen = try await store.remember(find: "Elen", replacement: "Ellen", now: now)
        now = now.addingTimeInterval(60)
        try await store.remember(find: "Bobb", replacement: "Bob", now: now)
        let model = makeModel(library, store: store)

        await model.arrived()

        XCTAssertEqual(model.corrections.count, 2)
        XCTAssertEqual(model.pending, [elen.id: ReplaceScreenModel.Pending(hits: 3, entries: 2)])
        XCTAssertEqual(model.pendingTotal, 3)

        // An open draft takes the entry out of the count on the next arrival.
        library.drafts[b] = TranscriptDraft(captureID: b, parentID: library.snapshots[b]?.currentRevisionID,
                                            openedAt: now, lastWriteAt: now, text: textB)
        await model.arrived()

        XCTAssertEqual(model.pending, [elen.id: ReplaceScreenModel.Pending(hits: 2, entries: 1)])
        XCTAssertEqual(model.pendingTotal, 2)
    }

    func testUseFillsFieldsAndPreviews() async throws {
        let library = makeLibrary()
        let store = CorrectionsStore(fileURL: correctionsURL)
        try await store.remember(find: "Elen", replacement: "Ellen", now: now)
        let model = makeModel(library, store: store)
        await model.arrived()
        let correction = try XCTUnwrap(model.corrections.first)

        await model.use(correction)

        XCTAssertEqual(model.find, "Elen")
        XCTAssertEqual(model.replacement, "Ellen")
        XCTAssertEqual(model.phase, .previewing)
        XCTAssertEqual(model.previews.map(\.id), [a, c, b])
    }

    func testSummaryCountsOnlyReplaced() async {
        let library = makeLibrary()
        let model = await previewed(library)
        library.put(b, text: "I met Elen twice.")

        await model.replace()

        XCTAssertEqual(model.phase, .done(ReplaceScreenModel.Summary(
            replacedHits: 2, replacedEntries: 1,
            skipped: [ReplaceResult(captureID: b, outcome: .skippedChanged)])))
        XCTAssertEqual(library.written, [a: "Ellen came. Ellen left."])
    }

    /// While a replace is running, a field edit, a preview, `use` and a second replace all
    /// leave it alone: the phase stays `.applying` and each entry is written once.
    func testSecondReplaceCannotStartWhileOneIsApplying() async {
        let library = makeLibrary()
        let model = await previewed(library)
        library.holdWrites = true

        let first = Task { await model.replace() }
        for _ in 0..<1000 where library.heldWrites.isEmpty { await Task.yield() }
        XCTAssertEqual(library.heldWrites.count, 1, "the first replace is suspended in its first write")
        XCTAssertEqual(model.phase, .applying)

        model.find = "Elenx"
        model.find = "Elen"
        await model.preview()
        await model.use(Correction(id: ULID.make(), find: "Elen", replacement: "Ellen",
                                   createdAt: now, lastAppliedAt: nil))
        XCTAssertEqual(model.phase, .applying)
        XCTAssertFalse(model.canReplace)
        let second = Task { await model.replace() }
        for _ in 0..<100 { await Task.yield() }

        library.releaseWrites()
        await first.value
        library.releaseWrites()
        await second.value

        XCTAssertEqual(library.writeCounts, [a: 1, b: 1])
        guard case .done = model.phase else {
            return XCTFail("expected .done, got \(model.phase)")
        }
    }

    /// The search index and the library rows are refreshed only by a rescan; a replace that
    /// changed something asks for exactly one, and one that changed nothing asks for none.
    func testReplaceRescansOnceWhenSomethingWasReplaced() async {
        let library = makeLibrary()
        let model = await previewed(library)
        XCTAssertEqual(library.rescanCount, 0)

        await model.replace()

        XCTAssertEqual(library.written.count, 2, "the replace itself ran")
        XCTAssertEqual(library.rescanCount, 1)
    }

    func testReplaceWithNothingReplacedDoesNotRescan() async {
        let library = makeLibrary()
        let model = await previewed(library)
        library.put(a, text: "Elen came back.")
        library.put(b, text: "I met Elen twice.")

        await model.replace()

        guard case .done(let summary) = model.phase else {
            return XCTFail("expected .done, got \(model.phase)")
        }
        XCTAssertEqual(summary.replacedEntries, 0)
        XCTAssertEqual(library.rescanCount, 0)
    }

    /// With no remembered corrections there is nothing to count, so arriving reads no chain.
    /// A count left over from a correction since forgotten is cleared.
    func testArrivedWithNoCorrectionsScansNothing() async throws {
        let library = makeLibrary()
        let store = CorrectionsStore(fileURL: correctionsURL)
        let elen = try await store.remember(find: "Elen", replacement: "Ellen", now: now)
        let model = makeModel(library, store: store)
        await model.arrived()
        XCTAssertEqual(model.pendingTotal, 3)

        try await store.forget(id: elen.id)
        let callsBefore = library.snapshotCalls
        await model.arrived()

        XCTAssertEqual(library.snapshotCalls, callsBefore, "no chain read with no corrections")
        XCTAssertEqual(model.corrections, [])
        XCTAssertEqual(model.pending, [:])
        XCTAssertEqual(model.pendingTotal, 0)

        // A first arrival with no corrections file at all reads no chain either.
        let freshLibrary = makeLibrary()
        let freshModel = makeModel(freshLibrary,
                                   store: CorrectionsStore(fileURL: dir.appendingPathComponent("none.json")))
        await freshModel.arrived()
        XCTAssertEqual(freshLibrary.snapshotCalls, 0)
    }

    func testArrivedWithOneCorrectionScansEveryEntry() async throws {
        let library = makeLibrary()
        let store = CorrectionsStore(fileURL: correctionsURL)
        try await store.remember(find: "Elen", replacement: "Ellen", now: now)
        let model = makeModel(library, store: store)

        await model.arrived()

        XCTAssertEqual(library.snapshotCalls, library.replaceableEntries.count)
    }

    func testBlankReplacementCannotReplace() async {
        let library = makeLibrary()
        let model = await previewed(library, replacement: "   ")
        XCTAssertEqual(model.phase, .previewing)
        XCTAssertEqual(model.tickedHitCount, 3)
        XCTAssertFalse(model.canReplace)

        await model.replace()

        XCTAssertEqual(model.phase, .previewing)
        XCTAssertEqual(library.written, [:])
    }
}

/// Answers per capture id. A closed draft becomes a new current revision holding the
/// written text, as the real store does.
final class ReplaceLibraryFake: ReplaceLibrary {
    var replaceableEntries: [EntryListItem] = []
    var snapshots: [String: EntryChainSnapshot] = [:]
    var drafts: [String: TranscriptDraft] = [:]
    /// The text each entry was last written with, by capture id.
    private(set) var written: [String: String] = [:]

    /// A fresh revision id with this text, as if the entry had been edited elsewhere.
    func put(_ captureID: String, text: String, editability: EntryChainSnapshot.Editability = .editable) {
        snapshots[captureID] = EntryChainSnapshot(
            editability: editability, currentRevisionID: ULID.make(), currentText: text,
            currentSource: .machineLive, revisionCount: 1, isForked: false, openDraft: nil,
            detachedMachineRevisions: [], orderedChain: [], chainByteSize: 0)
    }

    /// Every `chainSnapshot` call, so a test can tell a scan happened.
    private(set) var snapshotCalls = 0
    /// Every `rescan()` call.
    private(set) var rescanCount = 0

    func rescan() async -> Bool {
        rescanCount += 1
        return true
    }

    func chainSnapshot(for captureID: String) async -> EntryChainSnapshot {
        snapshotCalls += 1
        var snapshot = snapshots[captureID]!
        snapshot.openDraft = drafts[captureID]
        return snapshot
    }

    func machineTranscript(for captureID: String) async -> String? { nil }

    func openDraft(for captureID: String) async -> TranscriptDraft? { drafts[captureID] }

    /// Writes per capture id, so an overlapping second replace shows up as a 2.
    private(set) var writeCounts: [String: Int] = [:]
    /// While true, every `writeDraft` suspends until `releaseWrites()`.
    var holdWrites = false
    private(set) var heldWrites: [CheckedContinuation<Void, Never>] = []

    func releaseWrites() {
        holdWrites = false
        let held = heldWrites
        heldWrites = []
        held.forEach { $0.resume() }
    }

    func writeDraft(captureID: String, text: String, now: Date, expectedParentID: String) async throws {
        try await writeDraft(captureID: captureID, text: text, now: now)
    }

    func writeDraft(captureID: String, text: String, now: Date) async throws {
        if holdWrites {
            await withCheckedContinuation { heldWrites.append($0) }
        }
        written[captureID] = text
        writeCounts[captureID, default: 0] += 1
    }

    @discardableResult
    func closeDraft(captureID: String, reason: DraftCloseReason, now: Date) async throws -> String? {
        let editability = snapshots[captureID]!.editability
        put(captureID, text: written[captureID]!, editability: editability)
        return snapshots[captureID]!.currentRevisionID
    }
}
