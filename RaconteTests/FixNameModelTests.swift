import XCTest
@testable import Raconte

/// `FixNameModel` over a fake library. Four entries, in library order: `a` and `b` editable
/// with the misspelling, `d` editable without it, `c` read-only with it. Ids are minted
/// a, b, c, d, so library order (b, d, c, a) is not id order.
@MainActor
final class FixNameModelTests: XCTestCase {

    private let a = ULID.make()
    private let b = ULID.make()
    private let c = ULID.make()
    private let d = ULID.make()

    private let textA = "Elen came. Elen left."
    private let textB = "I met Elen."
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeLibrary() -> ReplaceLibraryFake {
        let library = ReplaceLibraryFake()
        let capturedAt = Date(timeIntervalSince1970: 1_700_000_000)
        library.replaceableEntries = [b, d, c, a].map { EntryListItem(captureID: $0, capturedAt: capturedAt) }
        library.put(a, text: textA)
        library.put(b, text: textB)
        library.put(c, text: "Elen again.", editability: .readOnlyMetadataUnreadable("Did not decode."))
        library.put(d, text: "Nothing here.")
        return library
    }

    private func previewed(_ library: ReplaceLibraryFake, right: String = "Ellen") async -> FixNameModel {
        let model = FixNameModel(library: library, wrong: "Elen", clock: { [now] in now })
        model.right = right
        await model.preview()
        return model
    }

    func testPreviewListsChangeableEntriesInLibraryOrderAndCountsTheRest() async {
        let model = await previewed(makeLibrary())

        XCTAssertEqual(model.phase, .previewing)
        XCTAssertEqual(model.previews.map(\.id), [b, a])
        XCTAssertEqual(model.previews.map(\.hits.count), [1, 2])
        XCTAssertEqual(model.hitCount, 3)
        XCTAssertEqual(model.blockedEntries, 1, "the read-only entry")
        XCTAssertTrue(model.canReplace)
    }

    func testAnEntryBeingEditedIsLeftAlone() async {
        let library = makeLibrary()
        library.drafts[b] = TranscriptDraft(captureID: b, parentID: library.snapshots[b]?.currentRevisionID,
                                            openedAt: now, lastWriteAt: now, text: textB)
        let model = await previewed(library)
        XCTAssertEqual(model.previews.map(\.id), [a])
        XCTAssertEqual(model.blockedEntries, 2)

        await model.replace()

        XCTAssertEqual(library.written, [a: "Ellen came. Ellen left."])
    }

    /// F2: on a flagged revision the text carries its voice tags, and a tag is not a name.
    func testATagOnAFlaggedEntryIsNotAHit() async {
        let library = ReplaceLibraryFake()
        library.replaceableEntries = [EntryListItem(captureID: a, capturedAt: now)]
        library.put(a, text: "LN: LN said hi", structured: true)
        let model = FixNameModel(library: library, wrong: "LN", clock: { [now] in now })
        model.right = "Ellen"
        await model.preview()

        let hits = model.previews.flatMap(\.hits)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.utf16Range, 4..<6, "the second LN, never the tag")
        XCTAssertEqual(model.hitCount, 1)

        await model.replace()
        XCTAssertEqual(library.written, [a: "LN: Ellen said hi"])
    }

    /// F2 control: the same text on an unflagged revision is plain words, tag-like start and all.
    func testATagLikeStartOnAnUnflaggedEntryIsAHit() async {
        let library = ReplaceLibraryFake()
        library.replaceableEntries = [EntryListItem(captureID: a, capturedAt: now)]
        library.put(a, text: "LN: LN said hi")
        let model = FixNameModel(library: library, wrong: "LN", clock: { [now] in now })
        model.right = "Ellen"
        await model.preview()

        XCTAssertEqual(model.hitCount, 2)
    }

    func testReplaceWritesEveryHitAndRescansOnce() async {
        let library = makeLibrary()
        let model = await previewed(library, right: " Ellen ")

        await model.replace()

        XCTAssertEqual(library.written, [a: "Ellen came. Ellen left.", b: "I met Ellen."])
        XCTAssertEqual(library.rescanCount, 1)
        XCTAssertEqual(model.phase, .done(.init(replacedHits: 3, replacedEntries: 2, skippedEntries: 0)))
    }

    func testChangingEitherFieldDropsThePreview() async {
        let library = makeLibrary()
        for change in [{ (m: FixNameModel) in m.wrong = "Elenn" }, { m in m.right = "Elena" }] {
            let model = await previewed(library)
            XCTAssertTrue(model.canReplace)

            change(model)

            XCTAssertEqual(model.phase, .idle)
            XCTAssertEqual(model.previews, [])
            XCTAssertEqual(model.blockedEntries, 0)
            await model.replace()
            XCTAssertEqual(library.written, [:])
        }
    }

    func testEntryChangedSinceThePreviewIsSkipped() async {
        let library = makeLibrary()
        let model = await previewed(library)
        library.put(b, text: "I met Elen twice.")

        await model.replace()

        XCTAssertEqual(library.written, [a: "Ellen came. Ellen left."])
        XCTAssertEqual(model.phase, .done(.init(replacedHits: 2, replacedEntries: 1, skippedEntries: 1)))
    }

    func testNothingReplacedDoesNotRescan() async {
        let library = makeLibrary()
        let model = await previewed(library)
        library.put(a, text: "Elen came back.")
        library.put(b, text: "I met Elen twice.")

        await model.replace()

        XCTAssertEqual(model.phase, .done(.init(replacedHits: 0, replacedEntries: 0, skippedEntries: 2)))
        XCTAssertEqual(library.rescanCount, 0)
    }

    func testBlankRightSpellingCannotPreview() async {
        let model = await previewed(makeLibrary(), right: "   ")
        XCTAssertFalse(model.canPreview)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(model.canReplace)
    }

    /// While a replace runs, a field edit, a preview and a second replace all leave it alone.
    func testSecondReplaceCannotStartWhileOneIsApplying() async {
        let library = makeLibrary()
        let model = await previewed(library)
        library.holdWrites = true

        let first = Task { await model.replace() }
        for _ in 0..<1000 where library.heldWrites.isEmpty { await Task.yield() }
        XCTAssertEqual(library.heldWrites.count, 1, "the first replace is suspended in its first write")

        model.wrong = "Elenx"
        model.wrong = "Elen"
        await model.preview()
        await model.replace()
        XCTAssertEqual(model.phase, .applying)

        library.releaseWrites()
        await first.value

        XCTAssertEqual(library.writeCounts, [a: 1, b: 1])
        XCTAssertEqual(model.phase, .done(.init(replacedHits: 3, replacedEntries: 2, skippedEntries: 0)))
    }

    func testPrefillDropsQuotesAndSpace() {
        XCTAssertEqual(SearchQuery(text: " Elen ").unquoted, "Elen")
        XCTAssertEqual(SearchQuery(text: "\u{201C}Mary Ann\u{201D}").unquoted, "Mary Ann")
        XCTAssertEqual(SearchQuery(text: "").unquoted, "")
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
    func put(_ captureID: String, text: String, editability: EntryChainSnapshot.Editability = .editable,
             structured: Bool = false) {
        snapshots[captureID] = EntryChainSnapshot(
            editability: editability, currentRevisionID: ULID.make(), currentText: text,
            currentSource: .machineLive, revisionCount: 1, isForked: false, openDraft: nil,
            detachedMachineRevisions: [], orderedChain: [], chainByteSize: 0,
            currentTextIsStructured: structured)
    }

    /// Every `rescan()` call.
    private(set) var rescanCount = 0

    func rescan() async -> Bool {
        rescanCount += 1
        return true
    }

    func chainSnapshot(for captureID: String) async -> EntryChainSnapshot {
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
        try await writeDraft(captureID: captureID, text: text, now: now, structured: false)
    }

    func editorSeedText(for captureID: String) async -> String? { snapshots[captureID]!.currentText }

    func writeDraft(captureID: String, text: String, now: Date, structured: Bool) async throws {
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
