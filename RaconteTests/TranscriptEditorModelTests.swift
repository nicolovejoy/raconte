import XCTest
@testable import Raconte

/// T7 Task 4 — the transcript editor's whole behaviour. `TranscriptEditorView` is a thin
/// binding over `TranscriptEditorModel`, so everything with a rule in it is here.
///
/// Two kinds of fixture, deliberately:
/// - **`FakeEditorStore`** for the states disk cannot express independently — a `writeDraft`
///   that throws while `chainSnapshot` still says `.editable` is exactly the field case
///   (an entry trashed on another screen while the editor is open) and exactly the case a
///   disk fixture can't build, because trashing it on disk would also flip the snapshot.
/// - **A real `LibraryScreenModel` over a temp directory** for the round-trip law: `done()`
///   must mint a revision whose `plainText` IS the edited text (design §15b.11). Only the
///   real splice can prove that; a fake would prove the test's own arithmetic.
@MainActor
final class TranscriptEditorModelTests: XCTestCase {

    private var containerRoot: URL!
    private var capturesRoot: URL { AppContainer.capturesRoot(containerRoot: containerRoot) }
    private let captureID = "01KYX77KK5QM15915EZBVXTQZ4"

    override func setUpWithError() throws {
        containerRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("TranscriptEditor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: captureDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: containerRoot)
    }

    // MARK: - Fixtures

    private var captureDirectory: URL {
        SegmentLayout.captureDirectory(capturesRoot: capturesRoot, captureID: captureID)
    }

    private var transcriptDirectory: URL {
        SegmentLayout.transcriptDirectory(captureDirectory: captureDirectory)
    }

    private var draftURL: URL {
        SegmentLayout.transcriptDraftURL(captureDirectory: captureDirectory)
    }

    private func store() -> TranscriptRevisionStore { TranscriptRevisionStore(capturesRoot: capturesRoot) }

    private func liveModel() -> LibraryScreenModel {
        LibraryScreenModel(capturesRoot: capturesRoot, journalsContainerRoot: containerRoot)
    }

    private func revision(_ id: String, source: RevisionSource = .machineLive, secondsOffset: Double = 0,
                          text: String) -> TranscriptRevision {
        TranscriptRevision(id: id, source: source,
                           createdAt: Date(timeIntervalSince1970: 1_700_000_000 + secondsOffset),
                           spans: [TranscriptSpan(text: text, anchor: .none)])
    }

    private func canonicalFileCount() throws -> Int {
        guard case .present(let files) = TranscriptRevisionStore.listing(captureDirectory: captureDirectory) else {
            return 0
        }
        return files.count
    }

    private func currentRevision() -> TranscriptRevision? {
        guard let load = TranscriptRevisionStore.loadChain(captureDirectory: captureDirectory) else { return nil }
        return TranscriptChain.current(TranscriptChain.ordered(load.revisions))
    }

    private func writeDraftFile(text: String, openedAt: Date, lastWriteAt: Date,
                                parentID: String? = nil) throws {
        try FileManager.default.createDirectory(at: transcriptDirectory, withIntermediateDirectories: true)
        let draft = TranscriptDraft(captureID: captureID, parentID: parentID, basedOnMachineID: parentID,
                                    openedAt: openedAt, lastWriteAt: lastWriteAt, text: text)
        try CaptureCoding.encoder().encode(draft).write(to: draftURL)
    }

    /// A capture whose sidecar exists and is undecodable — `.readOnlyMetadataUnreadable`.
    private func corruptSidecar() throws {
        try Data("{ not json".utf8)
            .write(to: SegmentLayout.entryMetadataURL(captureDirectory: captureDirectory))
    }

    private func markTrashed() throws {
        var metadata = EntryMetadata()
        metadata.trashedAt = Date(timeIntervalSince1970: 1_700_000_500)
        try EntryMetadataStore.write(metadata,
                                     url: SegmentLayout.entryMetadataURL(captureDirectory: captureDirectory))
    }

    /// A `live.jsonl` with one committed record — the machine transcript the degraded-chain
    /// refusal offers read-only (Q5).
    private func writeLiveLog(text: String) throws {
        let writer = LiveTranscriptWriter(captureDirectory: captureDirectory)
        try writer.open()
        try writer.append(TranscriptRecord(seq: 0, text: text,
                                           captureFrameStart: 0, captureFrameEnd: 20_000,
                                           generator: "SpeechTranscriber", locale: "en_US"))
        try writer.close()
    }

    private func editor(_ store: any TranscriptEditorStore,
                        debounce: ManualDebounce = ManualDebounce(),
                        clock: TestClock = TestClock(1_700_001_000)) -> TranscriptEditorModel {
        TranscriptEditorModel(captureID: captureID, store: store, debounce: debounce,
                              debounceSeconds: 2, clock: clock.callable)
    }

    // MARK: - 4.1 open()

    func testOpenOnHealthyChainStartsEditingWithCurrentText() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)

        let model = editor(liveModel())
        await model.open()

        XCTAssertEqual(model.state, .editing)
        XCTAssertEqual(model.text, "the machine text")
        XCTAssertFalse(model.hasUnsavedChanges)
        XCTAssertFalse(model.resumedFromDraft)
        XCTAssertNil(model.machineTranscript)
        XCTAssertTrue(model.showsTextEditor)
    }

    /// Resume beats reload: an open `draft.json` whose text differs from `current` is what
    /// the editor opens with. The fixture's draft and current text differ in BOTH directions
    /// (neither is a prefix or a truncation of the other), so returning `currentText` — the
    /// obvious wrong answer — cannot accidentally satisfy the assertion.
    func testOpenWithDraftResumesTheDraftTextNotCurrent() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        try writeDraftFile(text: "my half-finished edit",
                           openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                           lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                           parentID: "R0")

        let model = editor(liveModel())
        await model.open()

        XCTAssertEqual(model.state, .editing)
        XCTAssertEqual(model.text, "my half-finished edit")
        XCTAssertTrue(model.resumedFromDraft, "a draft differing from current is a resume")
        XCTAssertTrue(model.hasUnsavedChanges)
    }

    /// A draft whose text already equals `current` is not a "resume" to announce — there is
    /// nothing unsaved in it — even though the file is on disk and `done()` must still
    /// delete it.
    func testOpenWithDraftMatchingCurrentIsNotAnnouncedAsAResume() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        try writeDraftFile(text: "the machine text",
                           openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                           lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                           parentID: "R0")

        let model = editor(liveModel())
        await model.open()

        XCTAssertEqual(model.text, "the machine text")
        XCTAssertFalse(model.resumedFromDraft)
        XCTAssertFalse(model.hasUnsavedChanges)
    }

    /// Hazard (c), the `hasDraft` TOCTOU, going live now that the editor is the app's first
    /// real draft writer: `LibraryScreenModel.hasDraft` is a `nonisolated` existence check
    /// used by entry-open, and a draft written after it answers `false` is invisible to that
    /// caller. The behaviour pinned here is the editor's chosen answer — `open()` never
    /// consults `hasDraft`, it reads the draft itself through `chainSnapshot`, so a draft
    /// that appears after any such check is still resumed rather than silently discarded.
    func testOpenResumesADraftThatAppearedAfterHasDraftAnsweredFalse() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        let model = liveModel()
        XCTAssertFalse(model.hasDraft(captureID), "precondition: no draft yet")

        try writeDraftFile(text: "written after the check",
                           openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                           lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                           parentID: "R0")

        let editorModel = editor(model)
        await editorModel.open()

        XCTAssertEqual(editorModel.text, "written after the check")
    }

    /// Q4: trashed refuses outright — no text, no machine transcript, no edit-with-a-warning
    /// path. The fixture's chain is HEALTHY and non-empty (the snapshot still reports its
    /// `currentText` for the history panel), so "offers no text" is a real assertion rather
    /// than a fact about an empty fixture.
    func testOpenOnTrashedEntryRefusesAndOffersNoText() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        try markTrashed()

        let model = editor(liveModel())
        await model.open()

        XCTAssertEqual(model.state, .readOnly(.readOnlyTrashed))
        XCTAssertEqual(model.text, "")
        XCTAssertNil(model.machineTranscript)
        XCTAssertFalse(model.showsTextEditor)
        XCTAssertTrue(TranscriptEditorModel.readOnlySentence(.readOnlyTrashed).contains("Restore it first"))
    }

    /// Q5: a degraded chain refuses AND offers the un-edited machine transcript read-only.
    ///
    /// **This fixture replaces a vacuous one (Gate A finding I3 — the 7th of this project's
    /// recurring shape).** The original corrupted the ONLY canonical file, which makes a
    /// readable `current` structurally unrepresentable — so "the offer is the machine's words
    /// rather than the chain's" could not possibly be wrong, and the test proved nothing.
    /// Here the chain holds TWO revisions and only revision 0 is damaged, leaving revision 1 —
    /// the owner's own `.userEdit` — readable and reachable as `current`. The wrong answer is
    /// now representable, and it is exactly the one that shipped: the screen labelled the
    /// owner's private edit "the un-edited machine transcript".
    func testDegradedChainOffersTheMachineTranscriptNotTheOwnersOwnEdit() async throws {
        let revisionStore = store()
        try await revisionStore.append(revision("R0", text: "what the machine heard"),
                                       captureID: captureID)
        try await revisionStore.append(
            TranscriptRevision(id: "R1", source: .userEdit,
                               createdAt: Date(timeIntervalSince1970: 1_700_000_060),
                               spans: [TranscriptSpan(text: "MY PRIVATE EDIT", anchor: .none)],
                               parentID: "R0", basedOnMachineID: "R0"),
            captureID: captureID)
        try writeLiveLog(text: "what the machine heard")
        // Only revision 0 is damaged. Revision 1 stays readable — and is `current`.
        try Data("{ truncated".utf8).write(
            to: SegmentLayout.canonicalTranscriptURL(captureDirectory: captureDirectory, revision: 0))

        let model = editor(liveModel())
        await model.open()

        XCTAssertEqual(model.state, .readOnly(.readOnlyUnreadableRevision(file: 0)))
        XCTAssertEqual(model.text, "", "a degraded chain offers reading, never editing")
        XCTAssertFalse(model.showsTextEditor)
        XCTAssertEqual(model.machineTranscript, "what the machine heard",
                       "the offer must come from live.jsonl, never from the chain")
        XCTAssertNotEqual(model.machineTranscript, "MY PRIVATE EDIT",
                          "labelling the owner's own edit as the machine's words is the bug")
        XCTAssertTrue(TranscriptEditorModel.readOnlySentence(.readOnlyUnreadableRevision(file: 7))
                        .contains("7"),
                      "the sentence must name the actual file")
    }

    /// The whole-chain-unreadable case still behaves — kept as its own, deliberately
    /// degenerate fixture so the one above can stay non-degenerate without losing coverage.
    func testDegradedChainWithNoReadableRevisionStillOffersTheMachineTranscript() async throws {
        try FileManager.default.createDirectory(at: transcriptDirectory, withIntermediateDirectories: true)
        try Data("{ truncated".utf8).write(
            to: SegmentLayout.canonicalTranscriptURL(captureDirectory: captureDirectory, revision: 0))
        try writeLiveLog(text: "what the machine heard")

        let model = editor(liveModel())
        await model.open()

        XCTAssertEqual(model.state, .readOnly(.readOnlyUnreadableRevision(file: 0)))
        XCTAssertEqual(model.machineTranscript, "what the machine heard")
    }

    /// No log at all means nothing to offer — `nil`, never an empty box under a heading
    /// claiming there is a machine transcript to read.
    func testDegradedChainWithNoLogOffersNothing() async throws {
        try await store().append(revision("R0", text: "what the machine heard"), captureID: captureID)
        try Data("{ truncated".utf8).write(
            to: SegmentLayout.canonicalTranscriptURL(captureDirectory: captureDirectory, revision: 0))

        let model = editor(liveModel())
        await model.open()

        XCTAssertEqual(model.state, .readOnly(.readOnlyUnreadableRevision(file: 0)))
        XCTAssertNil(model.machineTranscript)
    }

    /// The other degraded-chain shape (§4.5a). It takes the same Q5 branch, but the offer
    /// comes back EMPTY and must — `live.jsonl` lives inside the very folder we could not
    /// read, so "refuse, then offer the machine transcript" has nothing to offer here. Pinned
    /// rather than left implicit, so nobody later reads the nil as a missed case and "fixes"
    /// it into a claim the disk cannot support.
    func testOpenOnUnreadableListingRefusesWithNoMachineTranscriptToOffer() async throws {
        try Data("not a directory".utf8).write(to: transcriptDirectory)

        let model = editor(liveModel())
        await model.open()

        guard case .readOnly(.readOnlyListingUnreadable(let reason)) = model.state else {
            return XCTFail("expected .readOnlyListingUnreadable, got \(model.state)")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertNil(model.machineTranscript, "the log lives inside the folder we cannot read")
        XCTAssertFalse(model.showsTextEditor)
        // Review finding 3: the diagnostic payload must reach the screen, not be swallowed by
        // a case that matched without binding it.
        XCTAssertTrue(TranscriptEditorModel.readOnlySentence(.readOnlyListingUnreadable(reason))
                        .contains(reason),
                      "the sentence must name the actual reason")
    }

    /// Re-opening the same model instance (navigate back into the editor) is a fresh session:
    /// a notice about a draft closed beneath the LAST session must not still be on screen.
    func testReopeningClearsTheBeneathSessionNotice() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        let library = liveModel()
        let clock = TestClock(1_700_001_000)
        let model = editor(library, clock: clock)
        await model.open()
        model.text = "an edit"
        model.textChanged()
        await model.flush()
        _ = await library.revisionStore.closeStaleDraftIfNeeded(
            captureID: captureID, now: Date(timeIntervalSince1970: 1_700_001_200))
        clock.now = Date(timeIntervalSince1970: 1_700_001_400)
        model.text = "an edit, continued"
        model.textChanged()
        await model.flush()
        XCTAssertTrue(model.draftClosedBeneathSession, "precondition")

        await model.open()

        XCTAssertFalse(model.draftClosedBeneathSession)
    }

    /// Hazard (b): `.readOnlyNoTranscript` is the one case where the STORE would let the
    /// write through — `writeDraft` against a capture with no chain succeeds and creates a
    /// `draft.json`. The editor owns this guard, so it must gate on editability and never on
    /// "the write didn't throw".
    func testOpenWithNothingTranscribedRefusesAndNeverWrites() async throws {
        let live = liveModel()
        let model = editor(live)
        await model.open()

        XCTAssertEqual(model.state, .readOnly(.readOnlyNoTranscript))
        XCTAssertNil(model.machineTranscript)

        model.text = "typing into a refused editor"
        model.textChanged()
        await model.flush()
        let done = await model.done()

        XCTAssertEqual(model.text, "", "text is unmodifiable in a read-only state")
        XCTAssertTrue(done, "leaving a read-only editor is not a failure")
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path),
                       "the store would have accepted this write — the editor must not make it")
        XCTAssertEqual(try canonicalFileCount(), 0)
    }

    // MARK: - Typed entries: an entry that never had audio

    private func mintBlankEntry() {
        XCTAssertEqual(BlankEntryMinter.create(capturesRoot: capturesRoot, journalID: nil,
                                               captureID: captureID,
                                               now: Date(timeIntervalSince1970: 1_700_000_000)),
                       captureID)
    }

    func testOpenOnBlankEntryStartsEditingWithEmptyText() async throws {
        mintBlankEntry()

        let model = editor(liveModel())
        await model.open()

        XCTAssertEqual(model.state, .editing)
        XCTAssertEqual(model.text, "")
        XCTAssertFalse(model.hasUnsavedChanges)
        XCTAssertTrue(model.isStructuredSession)
    }

    /// End to end on the real store: typing into a blank entry mints its first revision, a
    /// flagged `userEdit` with no parent, which the snapshot and the search text both read.
    func testTypingIntoABlankEntryMintsAFlaggedFirstRevision() async throws {
        mintBlankEntry()
        let typed = "first paragraph of words\n\nsecond paragraph here"

        let model = editor(liveModel())
        await model.open()
        model.text = typed
        model.textChanged()
        let done = await model.done()

        XCTAssertTrue(done)
        XCTAssertEqual(try canonicalFileCount(), 1, "exactly one revision")
        let current = try XCTUnwrap(currentRevision())
        XCTAssertEqual(current.source, .userEdit)
        XCTAssertNil(current.parentID)
        XCTAssertNotNil(current.textStructure)
        XCTAssertEqual(TranscriptChain.plainText(current), typed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path))

        let snapshot = EntryChainSnapshot.build(captureDirectory: captureDirectory)
        XCTAssertEqual(snapshot.editability, .editable)
        XCTAssertEqual(snapshot.currentText, typed)
        XCTAssertEqual(EntryTranscriptLoader.fullText(captureDirectory: captureDirectory), .text(typed))
    }

    /// End to end on the real store: a second edit of a typed entry chains onto the first,
    /// stays flagged, and carries the new words.
    func testASecondEditOfATypedEntryChainsOntoTheFirst() async throws {
        mintBlankEntry()

        let first = editor(liveModel())
        await first.open()
        first.text = "one"
        first.textChanged()
        let firstDone = await first.done()
        XCTAssertTrue(firstDone)

        let second = editor(liveModel())
        await second.open()
        XCTAssertEqual(second.state, .editing)
        XCTAssertEqual(second.text, "one")
        second.text = "one\n\ntwo"
        second.textChanged()
        let secondDone = await second.done()
        XCTAssertTrue(secondDone)

        let load = try XCTUnwrap(TranscriptRevisionStore.loadChain(captureDirectory: captureDirectory))
        let ordered = TranscriptChain.ordered(load.revisions)
        XCTAssertEqual(ordered.count, 2)
        let current = try XCTUnwrap(TranscriptChain.current(ordered))
        let root = try XCTUnwrap(ordered.first { $0.id != current.id })
        XCTAssertNil(root.parentID)
        XCTAssertEqual(current.parentID, root.id)
        XCTAssertNotNil(current.textStructure)
        XCTAssertEqual(TranscriptChain.plainText(current), "one\n\ntwo")
    }

    /// A draft left on a blank entry (typed, flushed, never Done) is resumed by a fresh
    /// editor, structured, so its save is still flagged.
    func testADraftOnABlankEntryResumesStructured() async throws {
        mintBlankEntry()
        let typed = "words typed before leaving\n\nand a second paragraph"

        let first = editor(liveModel())
        await first.open()
        first.text = typed
        first.textChanged()
        await first.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: draftURL.path))

        let second = editor(liveModel())
        await second.open()

        XCTAssertEqual(second.state, .editing)
        XCTAssertTrue(second.resumedFromDraft)
        XCTAssertTrue(second.isStructuredSession)
        XCTAssertEqual(second.text, typed)
    }

    func testOpeningABlankEntryAndTypingNothingWritesNothing() async throws {
        mintBlankEntry()

        let model = editor(liveModel())
        await model.open()
        let done = await model.done()

        XCTAssertTrue(done)
        XCTAssertEqual(try canonicalFileCount(), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path))
    }

    /// The owner ruling from Task 2: an undecodable `entry.json` gets its OWN case, never
    /// `.readOnlyTrashed`. Pinned here because the editor's sentence for it must not offer
    /// restore/delete affordances for an entry that is not in the trash.
    func testOpenWithUndecodableSidecarReportsItsOwnCaseNotTrashed() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        try corruptSidecar()

        let model = editor(liveModel())
        await model.open()

        guard case .readOnly(.readOnlyMetadataUnreadable(let reason)) = model.state else {
            return XCTFail("expected .readOnlyMetadataUnreadable, got \(model.state)")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertNil(model.machineTranscript)
        let sentence = TranscriptEditorModel.readOnlySentence(.readOnlyMetadataUnreadable(reason))
        XCTAssertFalse(sentence.lowercased().contains("trash"),
                       "a corrupt sidecar is not a tombstone: \(sentence)")
        // Review finding 3.
        XCTAssertTrue(sentence.contains(reason), "the sentence must name the actual reason")
    }

    // MARK: - 4.2 debounce

    /// Change detector on §12.1's window (review finding 4). Every behavioural test injects
    /// its own debounce window — they drive an injected timer — so the initializer's default
    /// was exercised by nothing at all: changing it to 20 s left the whole suite green. Same
    /// shape as `RevisionGrowthAlarmTests.testThresholdIsFifty`.
    func testDebounceWindowDefaultsToTwoSeconds() {
        XCTAssertEqual(TranscriptEditorModel.defaultDebounceSeconds, 2)

        let model = TranscriptEditorModel(captureID: captureID,
                                          store: FakeEditorStore.editable(currentText: "x"))

        XCTAssertEqual(model.debounceSeconds, 2,
                       "the initializer default must be the named constant, not its own literal")
    }

    /// §12.1's 2 s debounce, cancelled and re-armed per keystroke. Five keystrokes inside
    /// one window write NOTHING until the window elapses, and then write exactly once — the
    /// latest text, not five snapshots of a word being typed.
    ///
    /// No `Task.sleep` anywhere: the timer is injected (`ManualDebounce`), so this is an
    /// assertion rather than a race. `armCount` is load-bearing, not mock-gazing — it is the
    /// only deterministic witness that the keystroke SCHEDULED rather than wrote, which is
    /// the whole behaviour under test.
    func testKeystrokesInsideTheDebounceWindowProduceExactlyOneWrite() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        for typed in ["t", "th", "thi", "this", "this is mine"] {
            model.text = typed
            model.textChanged()
        }

        XCTAssertEqual(store.writeDraftCalls, [], "nothing may reach disk mid-word")
        XCTAssertEqual(debounce.armCount, 5, "every keystroke re-arms the window")
        XCTAssertTrue(debounce.isArmed)
        XCTAssertTrue(model.hasUnsavedChanges)

        await debounce.fire()

        XCTAssertEqual(store.writeDraftCalls, ["this is mine"],
                       "one write when the window elapses, of the latest text")
        XCTAssertFalse(model.hasUnsavedChanges)
    }

    /// The other half of the debounce, which no injected timer can pin: `TaskEditorDebounce`
    /// must CANCEL the window it already armed, or five keystrokes become five timers that
    /// all eventually fire. Tested directly on the shipping timer, so removing its
    /// `task?.cancel()` cannot pass the suite.
    ///
    /// The deliberate exception to "no sleeping in a debounce test": here the clock IS the
    /// subject. The window is 20 ms and the wait is an order of magnitude longer.
    func testTaskEditorDebounceCancelsThePreviouslyArmedWindow() async throws {
        let debounce = TaskEditorDebounce()
        let fired = Counter()

        for payload in ["first", "second", "third"] {
            debounce.arm(after: 0.02) { await fired.record(payload) }
        }
        try await Task.sleep(for: .milliseconds(400))

        let recorded = await fired.values
        XCTAssertEqual(recorded, ["third"], "re-arming must cancel the window it replaced")
    }

    /// Found while wiring the view (4.6). `TranscriptEditorView` observes the text with
    /// `.onChange(of: model.text)`, and SwiftUI compares values across body evaluations — so
    /// the moment `open()` fills the text and flips `state` to `.editing`, the body
    /// re-evaluates, the value has changed from `""`, and `textChanged()` fires for an edit
    /// nobody made. Left alone that arms the debounce and writes a `draft.json` for merely
    /// OPENING an entry to read it, and makes `hasUnsavedChanges` claim unsaved work.
    ///
    /// The editor must treat "the text is what I just loaded" as no change at all.
    func testOpeningAndLeavingWithoutTypingWritesNothing() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)

        let debounce = ManualDebounce()
        let model = editor(liveModel(), debounce: debounce)
        await model.open()

        model.textChanged()                 // what .onChange(of:) does on the load itself

        XCTAssertFalse(model.hasUnsavedChanges, "loading text is not an edit")
        XCTAssertFalse(debounce.isArmed, "no window may be armed for an edit nobody made")

        await debounce.fire()
        let done = await model.done()

        XCTAssertTrue(done)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path),
                       "opening an entry to read it must not leave a draft behind")
        XCTAssertEqual(try canonicalFileCount(), 1)
    }

    /// The other half: a resumed draft's text is likewise not a fresh edit, but it IS
    /// genuinely unsaved, so `hasUnsavedChanges` must stay true while the debounce stays
    /// unarmed. Two properties that a single "reset everything on load" fix would conflate.
    func testResumedDraftTextIsUnsavedButNotAFreshEdit() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        try writeDraftFile(text: "my half-finished edit",
                           openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                           lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                           parentID: "R0")

        let debounce = ManualDebounce()
        let model = editor(liveModel(), debounce: debounce)
        await model.open()

        model.textChanged()

        XCTAssertTrue(model.hasUnsavedChanges, "the draft really is unsaved work")
        XCTAssertFalse(debounce.isArmed, "but loading it is still not a keystroke")
    }

    // MARK: - 4.3 done()

    /// §2.5: a draft whose text equals `current` closes to NOTHING — the file is deleted and
    /// no revision is minted. The store already does this; what is pinned here is that the
    /// editor does not work around it (by skipping `closeDraft` and leaving the file, or by
    /// forcing a mint of text nobody changed).
    ///
    /// The fixture is a REAL resumed draft on disk, not an absent one: with no draft at all
    /// the "draft was deleted" assertion would hold vacuously.
    func testDoneWithUnchangedTextMintsNothingAndDeletesTheDraft() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        try writeDraftFile(text: "the machine text",
                           openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                           lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                           parentID: "R0")
        XCTAssertTrue(FileManager.default.fileExists(atPath: draftURL.path), "precondition")

        let model = editor(liveModel())
        await model.open()
        let done = await model.done()

        XCTAssertTrue(done)
        XCTAssertEqual(try canonicalFileCount(), 1, "nothing may be minted for an unchanged edit")
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path), "the draft is closed, not left")
    }

    /// The round-trip postcondition design §15b.11 makes law, through the real splice: after
    /// Done, `current` is a `.userEdit` revision whose flattened text IS what was typed.
    ///
    /// Deliberately edited in the MIDDLE (a word replaced, not appended): an implementation
    /// that concatenated, or that dropped the parent's spans, or that stored the whole text
    /// as one span, all differ here — where "append a suffix" would let several of them pass.
    func testDoneWithChangedTextMintsExactlyOneUserEditWhosePlainTextIsTheEdit() async throws {
        try await store().append(revision("R0", text: "the machine herd these words"),
                                 captureID: captureID)

        let model = editor(liveModel())
        await model.open()
        model.text = "the machine heard these words"
        model.textChanged()
        let done = await model.done()

        XCTAssertTrue(done)
        XCTAssertEqual(try canonicalFileCount(), 2, "exactly one new revision")
        let current = try XCTUnwrap(currentRevision())
        XCTAssertEqual(current.source, .userEdit)
        XCTAssertEqual(TranscriptChain.plainText(current), "the machine heard these words")
        XCTAssertEqual(current.parentID, "R0")
        XCTAssertEqual(current.basedOnMachineID, "R0")
        XCTAssertEqual(current.closedBy, .sessionEnd)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path))
        XCTAssertFalse(model.hasUnsavedChanges)
    }

    // MARK: - 4.4 failures are loud

    /// The 2026-08-03 detail-trash contract, applied to the editor: a save that failed says
    /// so and nothing dismisses. `chainSnapshot` still reports `.editable` here — the entry
    /// was trashed on another screen after this editor opened — which is precisely the
    /// disagreement a disk fixture cannot build.
    func testWriteDraftThrowSurfacesAsFailedAndKeepsTheText() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        model.text = "an edit that cannot be saved"
        model.textChanged()
        store.writeDraftError = TranscriptRevisionStoreError.trashedCapture
        await debounce.fire()

        guard case .failed(let reason) = model.state else {
            return XCTFail("expected .failed, got \(model.state)")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertEqual(model.text, "an edit that cannot be saved", "a failed save never eats the words")
        XCTAssertTrue(model.hasUnsavedChanges)
        XCTAssertTrue(model.isEditable, "the owner must be able to keep typing and try again")

        let done = await model.done()
        XCTAssertFalse(done, "the caller must not dismiss")
        XCTAssertEqual(store.closeDraftCalls, [], "a draft that never saved is not closed")
    }

    /// A later successful flush clears the failure — the banner must not outlive the problem.
    func testASuccessfulFlushAfterAFailureReturnsToEditing() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        model.text = "first try"
        model.textChanged()
        store.writeDraftError = TranscriptRevisionStoreError.trashedCapture
        await debounce.fire()
        guard case .failed = model.state else { return XCTFail("expected .failed, got \(model.state)") }

        store.writeDraftError = nil
        model.text = "second try"
        model.textChanged()
        await debounce.fire()

        XCTAssertEqual(model.state, .editing)
        // Attempts, not successes (see `FakeEditorStore.writeDraftCalls`): the failed first
        // write is recorded too, which makes this the stronger claim — the editor really did
        // try, fail, and then try again, rather than never having attempted the first one.
        XCTAssertEqual(store.writeDraftCalls, ["first try", "second try"])
    }

    /// A `closeDraft` that throws makes `done()` return `false`. The draft itself saved fine,
    /// so the words are safe on disk — but the screen must not pretend the edit was closed.
    func testCloseDraftThrowMakesDoneReturnFalse() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        model.text = "saved as a draft, but not closeable"
        model.textChanged()
        store.closeDraftError = TranscriptRevisionStoreError.revisionUnreadable(file: 3)

        let done = await model.done()

        XCTAssertFalse(done)
        XCTAssertEqual(store.writeDraftCalls, ["saved as a draft, but not closeable"],
                       "the flush still happened — only the close failed")
        guard case .failed = model.state else { return XCTFail("expected .failed, got \(model.state)") }
    }

    /// Review finding 1. The alert on a failed Done says "Try Done again" — so trying again
    /// must actually try. The failure mode this pins: the draft flushed successfully (so
    /// `hasUnsavedChanges` is false), then `closeDraft` threw. If the next `done()` decides
    /// whether to close by looking at `state`, the leftover `.failed` short-circuits it and
    /// the store is never reached again — the screen's own recovery affordance is dead
    /// against exactly the transient failures (I/O, a §15b.15 refusal that a re-promote
    /// clears) it exists for, and the only escape is typing a character.
    ///
    /// The store recovers between the two calls, so `closeDraftCalls.count` distinguishes
    /// "retried and succeeded" from "returned false without trying" — a single `done()`, as
    /// the original test made, cannot tell those apart.
    func testDoneRetriesTheCloseAfterATransientCloseFailure() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        model.text = "an edit worth keeping"
        model.textChanged()
        await debounce.fire()
        XCTAssertEqual(store.writeDraftCalls, ["an edit worth keeping"], "precondition: the draft saved")
        XCTAssertFalse(model.hasUnsavedChanges, "precondition: nothing left to flush")

        store.closeDraftError = TranscriptRevisionStoreError.revisionUnreadable(file: 3)
        let first = await model.done()
        XCTAssertFalse(first)
        XCTAssertEqual(store.closeDraftCalls.count, 1)
        guard case .failed = model.state else { return XCTFail("expected .failed, got \(model.state)") }

        store.closeDraftError = nil
        let second = await model.done()

        XCTAssertTrue(second, "a transient close failure must be retryable without typing")
        XCTAssertEqual(store.closeDraftCalls.count, 2, "the retry has to reach the store")
        XCTAssertEqual(model.state, .editing, "the banner must not outlive the problem")
    }

    /// The other side of the same fix: a flush that genuinely fails must still block the
    /// close, so "retryable" never becomes "closes over a draft that never saved".
    func testDoneStillRefusesToCloseWhileTheFlushItselfIsFailing() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let model = editor(store)
        await model.open()

        model.text = "an edit that cannot be saved"
        model.textChanged()
        store.writeDraftError = TranscriptRevisionStoreError.trashedCapture

        let first = await model.done()
        let second = await model.done()

        XCTAssertFalse(first)
        XCTAssertFalse(second)
        XCTAssertEqual(store.closeDraftCalls, [], "never close over a draft that never saved")
    }

    // MARK: - Navigating away IS Done (review finding 2)

    /// Ruling Q1: "Navigating away, backgrounding past the store's stale rules, and the Done
    /// button are the same path." The editor is a `navigationDestination` push, so system Back
    /// and interactive swipe-back are always available — and took neither path.
    ///
    /// The keystrokes here are still INSIDE the debounce window (the timer is never fired),
    /// which is the losing case: on Back, the model's only strong reference is the detail
    /// screen's `@State`, and the armed window holds `[weak self]`, so popping both screens
    /// inside 2 s deallocated the model and the pending `writeDraft` simply never happened —
    /// last keystrokes gone, no error, no trace.
    func testFinishIfNeededFlushesPendingKeystrokesAndClosesExactlyOnce() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        model.text = "typed, then backed out"
        model.textChanged()
        XCTAssertTrue(debounce.isArmed, "precondition: still inside the debounce window")

        let first = await model.finishIfNeeded()
        let second = await model.finishIfNeeded()

        XCTAssertTrue(first)
        XCTAssertTrue(second)
        XCTAssertEqual(store.writeDraftCalls, ["typed, then backed out"],
                       "the window's pending keystrokes must be written, not dropped")
        XCTAssertEqual(store.closeDraftCalls, [.sessionEnd],
                       "closed exactly once — the Done path and the pop path must not double-close")
    }

    /// The data-loss half, through the real store: back out inside the debounce window and the
    /// edit must be a minted revision, not a lost one. Without this, `EntryDetailView`'s
    /// `rescan()` + `refresh()` on dismissal re-renders the PRE-edit transcript, and the
    /// stale-draft sweep will not touch a seconds-old draft (`sessionEndSeconds = 90`) — so
    /// the owner backs out and watches their edit vanish.
    func testBackingOutInsideTheDebounceWindowMintsTheEdit() async throws {
        try await store().append(revision("R0", text: "the machine herd these words"),
                                 captureID: captureID)

        let debounce = ManualDebounce()
        let model = editor(liveModel(), debounce: debounce)
        await model.open()
        model.text = "the machine heard these words"
        model.textChanged()

        await model.finishIfNeeded()            // what popping the editor must do

        XCTAssertEqual(try canonicalFileCount(), 2)
        let current = try XCTUnwrap(currentRevision())
        XCTAssertEqual(TranscriptChain.plainText(current), "the machine heard these words")
        XCTAssertEqual(current.source, .userEdit)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path))
    }

    /// The idempotence guard is per SESSION, not per model. `EntryDetailView` holds ONE editor
    /// model in `@State` for the life of the screen, so a guard that never reset would make
    /// every visit after the first silently refuse to save.
    func testReopeningAllowsFinishingAgain() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let model = editor(store)
        await model.open()
        model.text = "first visit"
        model.textChanged()
        await model.finishIfNeeded()
        XCTAssertEqual(store.closeDraftCalls.count, 1, "precondition")

        await model.open()
        model.text = "second visit"
        model.textChanged()
        await model.finishIfNeeded()

        XCTAssertEqual(store.writeDraftCalls, ["first visit", "second visit"])
        XCTAssertEqual(store.closeDraftCalls.count, 2, "a second visit must be closeable too")
    }

    /// A finish that FAILED must not latch: the owner is gone, but the next attempt (a later
    /// visit, or the Done button after a failed Back) has to be able to try again.
    func testAFailedFinishDoesNotLatchAsFinished() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let model = editor(store)
        await model.open()
        model.text = "an edit"
        model.textChanged()
        store.closeDraftError = TranscriptRevisionStoreError.revisionUnreadable(file: 3)

        let failed = await model.finishIfNeeded()
        store.closeDraftError = nil
        let retried = await model.finishIfNeeded()

        XCTAssertFalse(failed)
        XCTAssertTrue(retried)
        XCTAssertEqual(store.closeDraftCalls.count, 2, "a failed finish must stay retryable")
    }

    /// Gate A Critical 2: a lost update. `open()` cleared the finished flag BEFORE its own
    /// `await`, while `finishIfNeeded()` assigned it AFTER its `await done()` — so a finish
    /// belonging to session ONE could latch the flag for session TWO, and session two's edit
    /// then never reached the store at all while `finishIfNeeded()` returned true.
    ///
    /// The interleaving is the ordinary one: Back, then Edit again while the close is still
    /// running. `closeDraft` decodes the whole chain before `persistHead`, so its window grows
    /// with chain size, and a one-word #37 correction is exactly the edit short enough never
    /// to reach the debounce and be saved on the way past.
    func testASessionOpenedWhileAFinishIsInFlightIsStillSaved() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        model.text = "session one"
        model.textChanged()

        store.gateCloseDraft = true
        let sessionOne = Task { await model.finishIfNeeded() }
        await waitUntilCloseIsGated(store)

        await model.open()                  // the owner taps Edit again, mid-close
        // The typing happens BEFORE session one is released — the ordering the owner actually
        // performs, and the one the previous version of this test stepped around by two lines.
        // Session one's `done()` then resumes INTO a live session that has unsaved work, and
        // its post-await `hasUnsavedChanges = false` / `sessionDraftOpenedAt = nil` land on
        // session two. This ordering catches both defects at once: the state clobber here, and
        // the `hasFinished` latch, since session one still completes before session two exits.
        model.text = "session two"
        model.textChanged()

        store.releaseClose()
        _ = await sessionOne.value

        let sessionTwoSaved = await model.finishIfNeeded()

        XCTAssertTrue(sessionTwoSaved)
        XCTAssertEqual(store.writeDraftCalls, ["session one", "session two"],
                       "session two's words must reach the store — reporting success while "
                       + "saving nothing is the whole defect")
        XCTAssertEqual(store.closeDraftCalls.count, 2, "session two must be closed too")
    }

    /// The same mechanism from the other side: two finishes racing WITHIN one session must
    /// close once, not twice. The message on the sequential test claims this ("the Done path
    /// and the pop path must not double-close") but sequential calls cannot show it — the
    /// first has already latched the flag before the second is made.
    func testTwoConcurrentFinishesInOneSessionCloseOnlyOnce() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let model = editor(store)
        await model.open()
        model.text = "typed once"
        model.textChanged()

        store.gateCloseDraft = true
        let viaOnDisappear = Task { await model.finishIfNeeded() }
        await waitUntilCloseIsGated(store)
        let viaDetailScreen = Task { await model.finishIfNeeded() }
        store.releaseClose()

        let first = await viaOnDisappear.value
        let second = await viaDetailScreen.value

        XCTAssertTrue(first)
        XCTAssertTrue(second)
        XCTAssertEqual(store.closeDraftCalls.count, 1,
                       "the two exit paths race on device; they must not mint twice")
    }

    /// `open()` must disarm the previous session's window. The ledger carried this as
    /// "unreachable today"; Gate A disproved that.
    func testOpeningANewSessionDisarmsThePreviousSessionsWindow() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()
        model.text = "session one"
        model.textChanged()
        XCTAssertTrue(debounce.isArmed, "precondition")

        await model.open()

        XCTAssertFalse(debounce.isArmed, "a new session must not inherit the old one's timer")
    }

    /// And the cancel race itself: a real `Task.sleep` can complete at the same instant
    /// `cancel()` arrives, so cancellation alone cannot be the guarantee. A window armed by a
    /// dead session must decline to do anything even if it does fire.
    func testAWindowArmedByADeadSessionDoesNothingIfItStillFires() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()
        model.text = "session one"
        model.textChanged()
        let staleWindow = debounce.capturePending()

        await model.open()
        model.text = "session two"
        model.textChanged()

        await staleWindow?()                // session one's timer fires late

        XCTAssertEqual(store.writeDraftCalls, [],
                       "a dead session's timer must not drive the live one")
    }

    /// Gate A Minor 4, paired with the loss path: `flush()` cancels the window on entry and
    /// the failure branch never re-armed it, so a failed save sat there with unsaved changes
    /// and retried nothing until the owner happened to type another character.
    func testAFailedFlushKeepsRetryingWithoutMoreTyping() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        model.text = "an edit"
        model.textChanged()
        store.writeDraftError = TranscriptRevisionStoreError.trashedCapture
        await debounce.fire()

        guard case .failed = model.state else { return XCTFail("expected .failed, got \(model.state)") }
        XCTAssertTrue(model.hasUnsavedChanges)
        XCTAssertTrue(debounce.isArmed, "a failed save must keep trying on its own")

        store.writeDraftError = nil
        await debounce.fire()

        XCTAssertEqual(model.state, .editing)
        XCTAssertFalse(model.hasUnsavedChanges)
        XCTAssertEqual(store.writeDraftCalls, ["an edit", "an edit"])
    }

    /// Re-review Minor, the other side of M4. `flush()`'s failure branch re-arms the window;
    /// `done()` used to return without cancelling it again. Against a PERMANENT refusal that
    /// left an invisible 2 s loop running for the life of the detail screen — the editor is
    /// already gone, so nothing on screen shows it — each turn paying an `openDraft` plus a
    /// whole-chain-decode `writeDraft` (#50's cost).
    ///
    /// The bound must not resurrect M4: a failure while the editor is still OPEN still retries
    /// without a keystroke, which `testAFailedFlushKeepsRetryingWithoutMoreTyping` pins.
    func testAFailedDoneLeavesNoBackgroundRetryLoopRunning() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        model.text = "an edit that can never be saved"
        model.textChanged()
        store.writeDraftError = TranscriptRevisionStoreError.trashedCapture

        let saved = await model.done()

        XCTAssertFalse(saved)
        XCTAssertFalse(debounce.isArmed,
                       "a failed Done must not leave a retry loop running behind a screen "
                       + "that has already gone")
        XCTAssertNotNil(model.unreportedSaveFailure, "it is reported instead of retried blindly")
    }

    /// The close-failure branch needs no bound of its own, and this asserts WHY rather than
    /// leaving it to be re-derived: `flush()` cancels on entry and re-arms only on its OWN
    /// failure, so a close that fails after a flush that succeeded has nothing armed behind
    /// it. Verified by mutation — removing a `cancel()` here changed nothing, so the line was
    /// dead and was deleted rather than shipped as reassurance. The assertion stays, so a
    /// future re-arm-on-success would be caught here.
    func testAFailedCloseLeavesNoBackgroundRetryLoopRunning() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()

        model.text = "an edit"
        model.textChanged()
        store.closeDraftError = TranscriptRevisionStoreError.revisionUnreadable(file: 3)

        let saved = await model.done()

        XCTAssertFalse(saved)
        XCTAssertFalse(debounce.isArmed)
    }

    /// Re-review Important: `open()`'s READ-ONLY branch wrote five live-session fields after
    /// its await with no token check — the guard covered only `machineTranscript` and `state`,
    /// and the sibling editable branch got the rule while the branch above it was missed.
    ///
    /// Reachable because `LibraryScreenModel.chainSnapshot` is a `Task.detached` read, so two
    /// overlapping opens resume in unspecified order, and `.task { await model.open() }` re-runs
    /// on every push while cancelling does not stop the in-flight detached read.
    ///
    /// Probe ordering: the read-only open suspends, the editable open completes, the read-only
    /// one is released LAST. The live session must survive it — otherwise the owner is looking
    /// at an empty text box over an entry that has a transcript, and typing + Done replaces
    /// `current` with only the new words.
    func testAReadOnlyOpenResumingLastMustNotEmptyTheLiveSession() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        store.snapshot.editability = .readOnlyTrashed
        let model = editor(store)

        store.gateChainSnapshot = true
        let readOnlyOpen = Task { await model.open() }
        await waitUntilSnapshotIsGated(store)

        store.snapshot.editability = .editable          // the entry is fine by the time #2 reads
        await model.open()
        XCTAssertEqual(model.state, .editing, "precondition: the live session is editable")
        XCTAssertEqual(model.text, "the machine text", "precondition: it loaded the transcript")

        store.releaseSnapshot()
        await readOnlyOpen.value                        // the dead session resumes last

        XCTAssertEqual(model.text, "the machine text",
                       "a dead session's read-only open must not empty the live editor")
        XCTAssertEqual(model.state, .editing)
        XCTAssertFalse(model.hasUnsavedChanges)
        XCTAssertTrue(model.showsTextEditor)
    }

    /// Re-review Minor: `flush()`'s dead-session early return skipped `writeDraft` entirely
    /// yet reported success, so `done()` went on to `closeDraft` and minted whatever stale
    /// `draft.json` was on disk instead of the text that is actually current. That contradicts
    /// this method's own stated rule — the dead session's WORK completes, only its STATE
    /// writes are skipped — which the guards after the write already honour.
    ///
    /// The interleaving the reviewer names: a draft exists (so `sessionDraftOpenedAt != nil`),
    /// and an `open()` lands during `noteDraftClosedBeneathSessionIfNeeded`'s `openDraft` await.
    func testADeadSessionsFlushStillWritesTheCurrentTextRatherThanLeavingAStaleDraft() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let model = editor(store)
        await model.open()

        // Session one flushes, so a draft exists and `sessionDraftOpenedAt` is set.
        model.text = "session one flushed"
        model.textChanged()
        await model.flush()
        XCTAssertEqual(store.writeDraftCalls, ["session one flushed"], "precondition")

        // Session one exits; its flush suspends inside the `openDraft` read.
        store.gateOpenDraft = true
        let sessionOneExit = Task { await model.finishIfNeeded() }
        await waitUntilOpenDraftIsGated(store)

        // Session two begins underneath it and carries unsaved words.
        await model.open()
        model.text = "session two, unsaved"
        model.textChanged()

        store.releaseOpenDraft()
        _ = await sessionOneExit.value

        XCTAssertEqual(store.writeDraftCalls.last, "session two, unsaved",
                       "the exit must write the text that is actually current, so the close "
                       + "that follows cannot mint a stale draft")
    }

    /// Polls until the gated `openDraft` has actually suspended.
    private func waitUntilOpenDraftIsGated(_ store: FakeEditorStore,
                                           file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<10_000 {
            if store.isOpenDraftGated { return }
            await Task.yield()
        }
        XCTFail("openDraft never reached the gate", file: file, line: line)
    }

    /// Polls until the gated `chainSnapshot` has actually suspended.
    private func waitUntilSnapshotIsGated(_ store: FakeEditorStore,
                                          file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<10_000 {
            if store.isSnapshotGated { return }
            await Task.yield()
        }
        XCTFail("chainSnapshot never reached the gate", file: file, line: line)
    }

    /// Polls until the gated `closeDraft` has actually suspended. Everything here is
    /// `@MainActor`, so yielding is what lets the finish task reach the gate.
    private func waitUntilCloseIsGated(_ store: FakeEditorStore,
                                       file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<10_000 {
            if store.isCloseGated { return }
            await Task.yield()
        }
        XCTFail("closeDraft never reached the gate", file: file, line: line)
    }

    /// Polls until the gated real-store `closeDraft` has actually suspended.
    private func waitUntilRealCloseIsGated(_ store: GatedCloseEditorStore,
                                           file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<10_000 {
            if store.isCloseGated { return }
            await Task.yield()
        }
        XCTFail("closeDraft never reached the gate", file: file, line: line)
    }

    // MARK: - Gate B Critical 1: a keystroke landing DURING this session's own close

    /// Gate B Critical 1 (data loss, probe-confirmed). `done()`'s close branch used to clear
    /// `hasUnsavedChanges` UNCONDITIONALLY after `closeDraft` returned. `closeDraft` is a long
    /// suspension (it decodes the whole chain before it mints), and the keyboard is still live
    /// while the screen dismisses — autocorrect, an IME commit, dictation, or one more typed
    /// character all land in `text` while it is parked. That character was not in the minted
    /// revision, and clearing the flag erased the only record it existed: `done()` returned
    /// `true`, and the next `open()` fell through to `snapshot.currentText` and overwrote the
    /// owner's visible words.
    ///
    /// NOT the `sessionID` race — this is ONE session throughout, which is why the token guard
    /// three lines above cannot help. `flush()` has had the symmetric guard all along
    /// (`if storedText == pending { hasUnsavedChanges = false }`); only `done()` lacked it.
    ///
    /// Against the REAL store, so the assertion is the one that matters: the CHAIN ends up
    /// containing what the owner saw. A fake could only prove the test's own arithmetic.
    func testAKeystrokeArrivingDuringThisSessionsCloseReachesTheChain() async throws {
        try await store().append(revision("R0", text: "hello world"), captureID: captureID)
        let gated = GatedCloseEditorStore(liveModel())
        let clock = TestClock(1_700_001_000)
        let model = editor(gated, clock: clock)
        await model.open()

        model.text = "hello world A"
        model.textChanged()

        gated.gateCloseDraft = true
        let exit = Task { await model.done() }
        await waitUntilRealCloseIsGated(gated)

        // Autocorrect/IME/dictation commits one more character while the close is parked.
        model.text = "hello world AB"
        model.textChanged()
        // Time passes across a close, so the injected clock must too. Left frozen, BOTH
        // minted revisions carry the same `createdAt` and `TranscriptChain.ordered` falls
        // through to comparing ULIDs whose timestamp halves are also identical — leaving a
        // random suffix to decide which one is `current`. That is a 50/50 flake in the test,
        // not in the fix (found the hard way in the Gate B fix wave); real `Date()` separates
        // two closes by microseconds.
        clock.now = clock.now.addingTimeInterval(1)

        gated.releaseClose()
        let saved = await exit.value

        XCTAssertTrue(saved, "nothing failed — the close succeeded twice")
        guard let current = currentRevision() else { return XCTFail("no current revision") }
        XCTAssertEqual(TranscriptChain.plainText(current), "hello world AB",
                       "the character typed during the close must be in the chain, not erased "
                       + "by an unconditional hasUnsavedChanges = false")
        XCTAssertFalse(model.hasUnsavedChanges, "everything visible really is on disk now")

        await model.open()
        XCTAssertEqual(model.text, "hello world AB",
                       "re-entry must not revert to a current that predates the last keystroke")
    }

    /// The same race with the keystroke arriving through the TEXT BINDING ALONE — no
    /// `textChanged()`, so `hasUnsavedChanges` is still `false` from the flush that just
    /// succeeded. Pins that the fix is the TEXT comparison (`storedText != pending`), not a
    /// flag check: a guard written as `if hasUnsavedChanges { ... }` would pass the test above
    /// and lose the words here. Reachable on device because `.onChange(of:)` delivery is not
    /// synchronous with the binding's write.
    func testALateKeystrokeThatNeverArmedTheDebounceStillReachesTheChain() async throws {
        try await store().append(revision("R0", text: "hello world"), captureID: captureID)
        let gated = GatedCloseEditorStore(liveModel())
        let clock = TestClock(1_700_001_000)
        let model = editor(gated, clock: clock)
        await model.open()

        model.text = "hello world A"
        model.textChanged()

        gated.gateCloseDraft = true
        let exit = Task { await model.done() }
        await waitUntilRealCloseIsGated(gated)

        model.text = "hello world AB"          // binding only — no textChanged()
        XCTAssertFalse(model.hasUnsavedChanges, "precondition: the flag says everything is saved")
        clock.now = clock.now.addingTimeInterval(1)   // see the sibling test: a frozen clock ties the order

        gated.releaseClose()
        let saved = await exit.value

        XCTAssertTrue(saved)
        guard let current = currentRevision() else { return XCTFail("no current revision") }
        XCTAssertEqual(TranscriptChain.plainText(current), "hello world AB")
    }

    /// Gate A Critical 1, reproduced against the real store. The pop path discarded
    /// `finishIfNeeded()`'s Bool, so a save that refused was completely silent: the screen has
    /// already popped, so `.failed` can never render, and the only copy of the words was
    /// released with the model. Locked rule 6 ("never dismiss-then-write"), the same shape as
    /// the 2026-08-03 detail-trash bug.
    ///
    /// The disagreement is the one this model's own doc comment names: the snapshot said
    /// `.editable` when the editor opened, and the entry was trashed from another surface
    /// while it was open.
    func testAFinishThatRefusedToSaveIsRecordedForReporting() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        let model = editor(liveModel())
        await model.open()

        model.text = "words that must not vanish"
        model.textChanged()
        try markTrashed()                       // trashed from another surface, editor open

        let saved = await model.finishIfNeeded()

        XCTAssertFalse(saved)
        XCTAssertNotNil(model.unreportedSaveFailure,
                        "a refusal on the way out must be reportable — the popped screen "
                        + "cannot show it itself")
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path),
                       "the words really are nowhere on disk")
        XCTAssertEqual(try canonicalFileCount(), 1, "nothing was minted")
        XCTAssertEqual(model.text, "words that must not vanish",
                       "the only copy left is the one on screen")
    }

    func testASuccessfulFinishRecordsNothingToReport() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        let model = editor(liveModel())
        await model.open()
        model.text = "an edit that saves fine"
        model.textChanged()

        let saved = await model.finishIfNeeded()

        XCTAssertTrue(saved)
        XCTAssertNil(model.unreportedSaveFailure)
    }

    func testAcknowledgingTheSaveFailureClearsIt() async {
        let store = FakeEditorStore.editable(currentText: "the machine text")
        let model = editor(store)
        await model.open()
        model.text = "an edit"
        model.textChanged()
        store.closeDraftError = TranscriptRevisionStoreError.revisionUnreadable(file: 3)
        _ = await model.finishIfNeeded()
        XCTAssertNotNil(model.unreportedSaveFailure, "precondition")

        model.acknowledgeSaveFailure()

        XCTAssertNil(model.unreportedSaveFailure)
    }

    /// What the alert's "Back to my edit" is worth. Re-entering after a failed save must NOT
    /// reload the entry over the unsaved words — that would quietly finish the job the failed
    /// save started. `EntryDetailView` holds one editor model for the life of the screen, so
    /// the words are still in memory and re-opening has to keep them.
    func testReopeningAfterAFailedSaveKeepsTheUnsavedTextAndCanThenSaveIt() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        let model = editor(liveModel())
        await model.open()
        model.text = "words that must not vanish"
        model.textChanged()
        try markTrashed()
        let refused = await model.finishIfNeeded()
        XCTAssertFalse(refused, "precondition: the save refused")

        // The owner restores the entry and taps "Back to my edit".
        try EntryMetadataStore.write(EntryMetadata(),
                                     url: SegmentLayout.entryMetadataURL(captureDirectory: captureDirectory))
        await model.open()

        XCTAssertEqual(model.text, "words that must not vanish",
                       "re-opening must not reload the entry over unsaved words")
        XCTAssertTrue(model.hasUnsavedChanges)
        XCTAssertEqual(model.state, .editing)

        let saved = await model.finishIfNeeded()

        XCTAssertTrue(saved)
        XCTAssertEqual(try canonicalFileCount(), 2)
        let current = try XCTUnwrap(currentRevision())
        XCTAssertEqual(TranscriptChain.plainText(current), "words that must not vanish")
    }

    /// Re-review Important, and the probe ordering: tap "Back to my edit" WITHOUT restoring
    /// the entry — the only thing the owner can actually do from that alert, since restoring
    /// requires leaving the detail screen, which drops the model and the words with it.
    ///
    /// The alert says "Your words are still here, unsaved." Its primary action must not be the
    /// thing that erases them. The sibling test below restores the entry first and therefore
    /// only ever pinned the transient case.
    func testReEnteringWhileStillRefusedKeepsTheUnsavedWordsVisible() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        let model = editor(liveModel())
        await model.open()
        model.text = "words that must not vanish"
        model.textChanged()
        try markTrashed()
        let refused = await model.finishIfNeeded()
        XCTAssertFalse(refused, "precondition: the save refused")

        await model.open()                  // "Back to my edit", entry still trashed

        XCTAssertEqual(model.state, .readOnly(.readOnlyTrashed))
        XCTAssertEqual(model.text, "words that must not vanish",
                       "the alert promises the words are still here — the button it offers "
                       + "must not be what erases them")
        XCTAssertTrue(model.hasUnsavedChanges)
        XCTAssertFalse(model.showsTextEditor, "still refused: readable and copyable, not editable")
    }

    /// A fresh visit to a trashed entry has nothing unsaved and must still offer no text —
    /// the preserve rule above must not turn into "always show something".
    func testAFreshVisitToATrashedEntryStillOffersNoText() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        try markTrashed()

        let model = editor(liveModel())
        await model.open()

        XCTAssertEqual(model.state, .readOnly(.readOnlyTrashed))
        XCTAssertEqual(model.text, "")
        XCTAssertFalse(model.hasUnsavedChanges)
    }

    /// The preserve rule must not fire when there is nothing unsaved, or every re-open would
    /// pin stale text over an entry that has genuinely moved on (a `.recovered` revision, a
    /// second device).
    func testReopeningWithNothingUnsavedReloadsFromTheChain() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        let model = editor(liveModel())
        await model.open()
        model.text = "an edit that saves fine"
        model.textChanged()
        let firstSave = await model.finishIfNeeded()
        XCTAssertTrue(firstSave, "precondition")

        await model.open()

        XCTAssertEqual(model.text, "an edit that saves fine",
                       "reloaded from the chain, which now holds the saved edit")
        XCTAssertFalse(model.hasUnsavedChanges)
    }

    // MARK: - 4.5 backgrounding

    /// `scenePhase` leaving `.active` calls `flush()`. What matters is the consequence: a
    /// SEPARATE editor opened afterwards resumes the flushed text, not the pre-edit text.
    /// Real store, so the resume travels through `draft.json` on disk exactly as it does on
    /// device after the app is backgrounded and comes back.
    func testBackgroundFlushIsResumedByASubsequentOpen() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)

        let first = editor(liveModel())
        await first.open()
        first.text = "typed, then backgrounded"
        first.textChanged()
        await first.flush()                     // what .onChange(of: scenePhase) does

        XCTAssertTrue(FileManager.default.fileExists(atPath: draftURL.path))
        XCTAssertFalse(first.hasUnsavedChanges)

        let second = editor(liveModel())
        await second.open()

        XCTAssertEqual(second.text, "typed, then backgrounded")
        XCTAssertTrue(second.resumedFromDraft)
        XCTAssertEqual(try canonicalFileCount(), 1, "a flush is a draft write, never a mint")
    }

    /// Hazard (a): `EntryDetailView.refresh()` also runs after a backdate save/clear and a
    /// journal move, each closing drafts idle past `DraftPolicy.sessionEndSeconds` with
    /// reason `.recovered` — so an idle-but-open editor's draft really is minted and deleted
    /// beneath it. The editor must notice, keep every visible character, and write forward
    /// from the recovered revision rather than over it.
    func testADraftClosedBeneathTheSessionIsNoticedAndTheEditWritesForward() async throws {
        try await store().append(revision("R0", text: "the machine text"), captureID: captureID)
        let library = liveModel()
        let clock = TestClock(1_700_001_000)
        let model = editor(library, clock: clock)
        await model.open()

        model.text = "first pass of my edit"
        model.textChanged()
        await model.flush()

        // Two minutes idle, then an unrelated backdate save runs refresh() → the stale-draft
        // sweep closes THIS draft into a `.recovered` revision and deletes the file.
        let recovered = await library.revisionStore.closeStaleDraftIfNeeded(
            captureID: captureID, now: Date(timeIntervalSince1970: 1_700_001_200))
        clock.now = Date(timeIntervalSince1970: 1_700_001_400)
        XCTAssertNotNil(recovered, "precondition: the sweep really did close our draft")
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path))
        XCTAssertFalse(model.draftClosedBeneathSession, "nothing has looked yet")

        model.text = "first pass of my edit, continued"
        model.textChanged()
        await model.flush()

        XCTAssertTrue(model.draftClosedBeneathSession, "the editor must notice, not carry on blind")
        XCTAssertEqual(model.text, "first pass of my edit, continued", "no visible character is lost")

        let draft = try XCTUnwrap(TranscriptRevisionStore.readDraft(captureDirectory: captureDirectory))
        XCTAssertEqual(draft.text, "first pass of my edit, continued")
        XCTAssertEqual(draft.parentID, recovered,
                       "the fresh draft is parented on the recovered revision, not on the one it replaced")

        let closed = await model.done()
        XCTAssertTrue(closed)
        let current = try XCTUnwrap(currentRevision())
        XCTAssertEqual(TranscriptChain.plainText(current), "first pass of my edit, continued")
        XCTAssertEqual(current.parentID, recovered)
        XCTAssertEqual(try canonicalFileCount(), 3, "R0, the recovered revision, and this one")
    }

    // MARK: - Structure in the text (editor structure, Task 4)

    /// An entry with marks: the reading view shows two paragraphs and a voice, the current
    /// revision's flat text has neither. The fake's seed stands in for what
    /// `LibraryScreenModel.editorSeedText` builds from the marks.
    private func markedEntryStore(draft: TranscriptDraft? = nil) -> FakeEditorStore {
        let store = FakeEditorStore.editable(currentText: "A B", draft: draft)
        store.seedText = "LN: A\n\nB"
        return store
    }

    func testOpenWithNoDraftShowsTheSeedText() async {
        let model = editor(markedEntryStore())
        await model.open()

        XCTAssertEqual(model.state, .editing)
        XCTAssertEqual(model.text, "LN: A\n\nB")
        XCTAssertFalse(model.hasUnsavedChanges, "the seed is a view of what is saved, not an edit")
        XCTAssertFalse(model.resumedFromDraft)
    }

    /// The seed differs from the current text, so any "unchanged?" test against the current
    /// text would write a draft here and mint a revision nobody asked for.
    func testOpenAndFinishWithoutTypingWritesNothing() async {
        let store = markedEntryStore()
        let debounce = ManualDebounce()
        let model = editor(store, debounce: debounce)
        await model.open()
        // What the view's `.onChange` delivers when `open()` fills the text.
        model.textChanged()
        await debounce.fire()
        await model.flush()

        let closed = await model.done()

        XCTAssertTrue(closed)
        XCTAssertEqual(store.writeDraftCalls, [])
        XCTAssertNil(store.draftOnDisk)
    }

    /// The same, through the pop path the view's `onDisappear` takes.
    func testOpenAndLeaveWithoutTypingWritesNothing() async {
        let store = markedEntryStore()
        let model = editor(store)
        await model.open()

        let closed = await model.finishIfNeeded()

        XCTAssertTrue(closed)
        XCTAssertEqual(store.writeDraftCalls, [])
    }

    func testStructuredSessionWritesStructuredDrafts() async {
        let store = markedEntryStore()
        let model = editor(store)
        await model.open()

        model.text = "LN: A\n\nB and more"
        model.textChanged()
        await model.flush()

        XCTAssertEqual(store.writeDraftCalls, ["LN: A\n\nB and more"])
        XCTAssertEqual(store.writeDraftStructured, [true])
    }

    /// Review Focus 5, the model half: typing one character and deleting it leaves a draft
    /// on disk holding the extra character. The deletion must be written, even though the
    /// text is back to what the session opened on.
    func testTypeAndDeleteRewritesTheDraftWithTheSeed() async {
        let store = markedEntryStore()
        let model = editor(store)
        await model.open()

        model.text = "LN: A\n\nBx"
        model.textChanged()
        await model.flush()
        model.text = "LN: A\n\nB"
        model.textChanged()
        let closed = await model.done()

        XCTAssertTrue(closed)
        XCTAssertEqual(store.writeDraftCalls, ["LN: A\n\nBx", "LN: A\n\nB"])
        XCTAssertEqual(store.writeDraftStructured, [true, true])
        XCTAssertEqual(store.closeDraftCalls, [.sessionEnd])
    }

    func testResumingAStructuredDraftStaysStructured() async {
        let draft = TranscriptDraft(captureID: captureID, parentID: ULID.make(),
                                    openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                                    lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                                    text: "LN: A\n\nB, half done", structured: true)
        let store = markedEntryStore(draft: draft)
        let model = editor(store)
        await model.open()

        XCTAssertEqual(model.text, "LN: A\n\nB, half done")
        XCTAssertTrue(model.resumedFromDraft)

        model.text = "LN: A\n\nB, done"
        model.textChanged()
        await model.flush()

        XCTAssertEqual(store.writeDraftStructured, [true])
    }

    /// A structured draft that holds exactly the seed (a character typed and deleted, then
    /// the app quit) is not "your unsaved edit": it shows nothing the reading view did not.
    func testResumingAStructuredDraftEqualToTheSeedIsNotAResume() async {
        let draft = TranscriptDraft(captureID: captureID, parentID: ULID.make(),
                                    openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                                    lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                                    text: "LN: A\n\nB", structured: true)
        let model = editor(markedEntryStore(draft: draft))
        await model.open()

        XCTAssertEqual(model.text, "LN: A\n\nB")
        XCTAssertFalse(model.resumedFromDraft)
        XCTAssertFalse(model.hasUnsavedChanges)
    }

    /// Review Focus 1: a draft the old editor left (flat text, no `structured` key) keeps the
    /// session unstructured, so saving does not flag the revision and the entry keeps its
    /// marks.
    func testResumingAnUnstructuredDraftStaysUnstructured() async {
        let draft = TranscriptDraft(captureID: captureID, parentID: ULID.make(),
                                    openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                                    lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                                    text: "A B, an old edit")
        XCTAssertNil(draft.structured, "precondition: decodes as the old editor's draft")
        let store = markedEntryStore(draft: draft)
        let model = editor(store)
        await model.open()

        XCTAssertEqual(model.text, "A B, an old edit", "the draft's text, never the seed")
        XCTAssertTrue(model.resumedFromDraft)

        model.text = "A B, an old edit, finished"
        model.textChanged()
        await model.flush()

        XCTAssertEqual(store.writeDraftStructured, [false])
    }

    /// The same old draft, closed for real: the minted revision is not flagged, and the
    /// reading view still takes its structure from the marker log.
    func testResumingAnOldDraftOnDiskMintsAnUnflaggedRevision() async throws {
        let r0 = ULID.make()
        try await store().append(revision(r0, text: "the machine text"), captureID: captureID)
        try writeDraftFile(text: "the machine text, edited by the old editor",
                           openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                           lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                           parentID: r0)
        let model = editor(liveModel())
        await model.open()
        XCTAssertEqual(model.text, "the machine text, edited by the old editor")

        model.text = "the machine text, edited by the old editor, then the new one"
        model.textChanged()
        let closed = await model.done()

        XCTAssertTrue(closed)
        let current = try XCTUnwrap(currentRevision())
        XCTAssertEqual(TranscriptChain.plainText(current),
                       "the machine text, edited by the old editor, then the new one")
        XCTAssertNil(current.textStructure)
    }

    /// A failed seed read is not an empty transcript. The editor keeps the current text, and
    /// opening then leaving still writes nothing.
    func testFailedSeedReadKeepsTheCurrentText() async {
        let store = FakeEditorStore.editable(currentText: "A B")
        store.seedReadFails = true
        let model = editor(store)
        await model.open()

        XCTAssertEqual(model.state, .editing)
        XCTAssertEqual(model.text, "A B")
        XCTAssertFalse(model.hasUnsavedChanges)

        let closed = await model.done()
        XCTAssertTrue(closed)
        XCTAssertEqual(store.writeDraftCalls, [])
    }

    /// F4: a session whose seed read failed opened on the flat current text, not on the
    /// entry's structure, so it must not flag what it saves: on an unflagged parent the
    /// revision stays unflagged and keeps its marks.
    func testFailedSeedReadWritesUnstructuredDrafts() async {
        let store = FakeEditorStore.editable(currentText: "A B")
        store.seedReadFails = true
        let model = editor(store)
        await model.open()

        model.text = "A B and more"
        model.textChanged()
        await model.flush()

        XCTAssertEqual(store.writeDraftCalls, ["A B and more"])
        XCTAssertEqual(store.writeDraftStructured, [false])
    }

    /// F5: the help line describes tags, which only mean something in a structured session.
    func testIsStructuredSessionFollowsHowTheSessionOpened() async {
        let fresh = editor(markedEntryStore())
        await fresh.open()
        XCTAssertTrue(fresh.isStructuredSession, "no draft: opened on the seed")

        let structuredDraft = TranscriptDraft(captureID: captureID, parentID: ULID.make(),
                                              openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                                              lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                                              text: "LN: A\n\nB, half done", structured: true)
        let resumedStructured = editor(markedEntryStore(draft: structuredDraft))
        await resumedStructured.open()
        XCTAssertTrue(resumedStructured.isStructuredSession, "a structured draft")

        let flatDraft = TranscriptDraft(captureID: captureID, parentID: ULID.make(),
                                        openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                                        lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                                        text: "A B, an old edit")
        let resumedFlat = editor(markedEntryStore(draft: flatDraft))
        await resumedFlat.open()
        XCTAssertFalse(resumedFlat.isStructuredSession, "an old flat draft")

        let failedStore = FakeEditorStore.editable(currentText: "A B")
        failedStore.seedReadFails = true
        let failed = editor(failedStore)
        await failed.open()
        XCTAssertFalse(failed.isStructuredSession, "a failed seed read")
    }

    /// A re-open that keeps unsaved words keeps the session's structure: the words were
    /// typed into the seed, so they are still structured when they finally save.
    func testReopenWithUnsavedWordsStaysStructured() async {
        let store = markedEntryStore()
        let model = editor(store)
        await model.open()
        model.text = "LN: A\n\nB and more"
        model.textChanged()
        store.writeDraftError = TranscriptRevisionStoreError.allocationCollision
        let wrote = await model.flush()
        XCTAssertFalse(wrote, "precondition: the save failed, so the words are unsaved")

        await model.open()
        XCTAssertEqual(model.text, "LN: A\n\nB and more", "precondition: the words survived")
        store.writeDraftError = nil
        await model.flush()

        XCTAssertEqual(store.writeDraftCalls.last, "LN: A\n\nB and more")
        XCTAssertEqual(store.writeDraftStructured.last, true)
    }

    /// The mirror: words typed into an old flat draft stay unstructured across the re-open.
    func testReopenWithUnsavedWordsStaysUnstructured() async {
        let draft = TranscriptDraft(captureID: captureID, parentID: ULID.make(),
                                    openedAt: Date(timeIntervalSince1970: 1_700_000_900),
                                    lastWriteAt: Date(timeIntervalSince1970: 1_700_000_950),
                                    text: "A B, an old edit")
        let store = markedEntryStore(draft: draft)
        let model = editor(store)
        await model.open()
        model.text = "A B, an old edit, more"
        model.textChanged()
        store.writeDraftError = TranscriptRevisionStoreError.allocationCollision
        let wrote = await model.flush()
        XCTAssertFalse(wrote, "precondition: the save failed, so the words are unsaved")

        await model.open()
        XCTAssertEqual(model.text, "A B, an old edit, more", "precondition: the words survived")
        store.writeDraftError = nil
        await model.flush()

        XCTAssertEqual(store.writeDraftCalls.last, "A B, an old edit, more")
        XCTAssertEqual(store.writeDraftStructured.last, false)
    }

    func testStructureHelpIsTheSpecCopy() {
        XCTAssertEqual(TranscriptEditorModel.structureHelp,
                       "A blank line starts a paragraph. LN: or BN: at the start of a paragraph sets the voice.")
    }

    func testStartPromptIsTheSpecCopy() {
        XCTAssertEqual(TranscriptEditorModel.startPrompt, "Start typing")
    }

    /// Only the empty string shows the prompt: a lone space or newline is a typed
    /// character, and the prompt would sit on top of it.
    func testStartPromptShowsOnlyForTheEmptyText() {
        XCTAssertTrue(TranscriptEditorModel.showsStartPrompt(text: ""))
        XCTAssertFalse(TranscriptEditorModel.showsStartPrompt(text: " "))
        XCTAssertFalse(TranscriptEditorModel.showsStartPrompt(text: "\n"))
        XCTAssertFalse(TranscriptEditorModel.showsStartPrompt(text: "a"))
    }
}

// MARK: - Doubles

/// Records what a debounce actually fired, across actor boundaries.
actor Counter {
    private(set) var values: [String] = []
    func record(_ value: String) { values.append(value) }
}

/// A clock the test advances by hand. Revision order is `(createdAt, id)`, so a fixture
/// where the editor's own clock stands still while an unrelated sweep mints a revision
/// "later" would put the sweep's revision at the head of the chain — a fixture artifact, not
/// the behaviour under test. Advancing this makes the ordering the real one.
final class TestClock: @unchecked Sendable {
    var now: Date

    init(_ epochSeconds: TimeInterval) { self.now = Date(timeIntervalSince1970: epochSeconds) }

    var callable: @Sendable () -> Date { { [self] in now } }
}

/// A debounce whose timer only fires when the test says so — no `Task.sleep` anywhere, so
/// "N keystrokes produce one write" is a deterministic assertion, not a race.
@MainActor
final class ManualDebounce: EditorDebounce {
    private(set) var armCount = 0
    private(set) var cancelCount = 0
    private var pending: (@MainActor () async -> Void)?

    var isArmed: Bool { pending != nil }

    func arm(after seconds: TimeInterval, _ fire: @escaping @MainActor () async -> Void) {
        armCount += 1
        pending = fire
    }

    func cancel() {
        cancelCount += 1
        pending = nil
    }

    /// Fires the one armed action, if any — what a real 2 s window elapsing does.
    func fire() async {
        let action = pending
        pending = nil
        await action?()
    }

    /// Takes the armed action WITHOUT firing it, so a test can fire it later — after a
    /// `cancel()` it would never have survived. That models the real cancel race: `Task.sleep`
    /// completing at the same instant `cancel()` arrives, which no amount of cancelling can
    /// rule out. What must save us there is the closure's own session check.
    func capturePending() -> (@MainActor () async -> Void)? { pending }
}

/// A store the test drives directly, for the disagreements disk cannot express: a
/// `chainSnapshot` that says `.editable` while `writeDraft`/`closeDraft` refuse.
@MainActor
/// Wraps a REAL store (`LibraryScreenModel`) and suspends the NEXT `closeDraft` at its
/// entry until `releaseClose()`. Everything else passes straight through, so the chain on
/// disk is minted by the real splice — which is the whole point: the Gate B Critical 1
/// assertion is "the chain ends up containing what the owner saw", and only the real store
/// can answer that.
///
/// Not a mode on `FakeEditorStore`: that type answers from an in-memory snapshot it never
/// mints into, so `currentText` after a close is whatever the test set, not what the store
/// produced — it cannot distinguish a re-flush that worked from one that did nothing.
final class GatedCloseEditorStore: TranscriptEditorStore {
    private let wrapped: any TranscriptEditorStore

    /// Suspends the NEXT `closeDraft` only — one-shot, so a second close (the re-flush's)
    /// runs through unimpeded, exactly as it would on device where the window is a real
    /// suspension the owner's next keystroke happens to fall inside.
    var gateCloseDraft = false
    private var closeGate: CheckedContinuation<Void, Never>?
    var isCloseGated: Bool { closeGate != nil }

    private(set) var closeDraftCalls: [DraftCloseReason] = []
    private(set) var writeDraftCalls: [String] = []

    init(_ wrapped: any TranscriptEditorStore) { self.wrapped = wrapped }

    func releaseClose() {
        let gate = closeGate
        closeGate = nil
        gate?.resume()
    }

    func chainSnapshot(for captureID: String) async -> EntryChainSnapshot {
        await wrapped.chainSnapshot(for: captureID)
    }

    func machineTranscript(for captureID: String) async -> String? {
        await wrapped.machineTranscript(for: captureID)
    }

    func openDraft(for captureID: String) async -> TranscriptDraft? {
        await wrapped.openDraft(for: captureID)
    }

    func editorSeedText(for captureID: String) async -> String? {
        await wrapped.editorSeedText(for: captureID)
    }

    func writeDraft(captureID: String, text: String, now: Date, structured: Bool) async throws {
        writeDraftCalls.append(text)
        try await wrapped.writeDraft(captureID: captureID, text: text, now: now, structured: structured)
    }

    @discardableResult
    func closeDraft(captureID: String, reason: DraftCloseReason, now: Date) async throws -> String? {
        closeDraftCalls.append(reason)
        if gateCloseDraft {
            gateCloseDraft = false
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                closeGate = continuation
            }
        }
        return try await wrapped.closeDraft(captureID: captureID, reason: reason, now: now)
    }
}

final class FakeEditorStore: TranscriptEditorStore {
    var snapshot: EntryChainSnapshot
    var machineTranscriptText: String?
    var draftOnDisk: TranscriptDraft?
    var writeDraftError: (any Error)?
    var closeDraftError: (any Error)?

    /// Suspends the NEXT `closeDraft` until `releaseClose()`, so a test can hold a finish
    /// mid-flight and start a second editing session underneath it — the interleaving Gate A
    /// probed. Real `closeDraft` suspends for a genuinely long time (it decodes the whole
    /// chain before `persistHead`), so this is not a contrived window.
    var gateCloseDraft = false
    private var closeGate: CheckedContinuation<Void, Never>?
    var isCloseGated: Bool { closeGate != nil }

    /// Suspends the NEXT `chainSnapshot` until `releaseSnapshot()`. The answer is captured
    /// BEFORE suspending, so a gated open sees the disk as it was when it started — which is
    /// exactly what `LibraryScreenModel.chainSnapshot`'s `Task.detached` read does, and why two
    /// overlapping `open()`s can resume in either order.
    /// Suspends the NEXT `openDraft` until `releaseOpenDraft()` — the await inside
    /// `noteDraftClosedBeneathSessionIfNeeded`, which is where an `open()` can land mid-flush.
    var gateOpenDraft = false
    private var openDraftGate: CheckedContinuation<Void, Never>?
    var isOpenDraftGated: Bool { openDraftGate != nil }

    func releaseOpenDraft() {
        let gate = openDraftGate
        openDraftGate = nil
        gate?.resume()
    }

    var gateChainSnapshot = false
    private var snapshotGate: CheckedContinuation<Void, Never>?
    var isSnapshotGated: Bool { snapshotGate != nil }

    func releaseSnapshot() {
        let gate = snapshotGate
        snapshotGate = nil
        gate?.resume()
    }

    func releaseClose() {
        let gate = closeGate
        closeGate = nil
        gate?.resume()
    }

    /// ATTEMPTS, not successes — both are recorded before the configured error is thrown.
    /// Recording only what succeeded makes "did the retry reach the store at all?"
    /// unanswerable, which is exactly the question review finding 1 turns on.
    private(set) var writeDraftCalls: [String] = []
    private(set) var closeDraftCalls: [DraftCloseReason] = []
    private(set) var snapshotCalls = 0

    init(snapshot: EntryChainSnapshot) {
        self.snapshot = snapshot
    }

    static func editable(currentText: String, draft: TranscriptDraft? = nil) -> FakeEditorStore {
        FakeEditorStore(snapshot: EntryChainSnapshot(
            editability: .editable, currentRevisionID: "R0", currentText: currentText,
            currentSource: .machineLive, revisionCount: 1, isForked: false, openDraft: draft,
            detachedMachineRevisions: [], orderedChain: [], chainByteSize: 0))
    }

    func chainSnapshot(for captureID: String) async -> EntryChainSnapshot {
        snapshotCalls += 1
        let answer = snapshot
        if gateChainSnapshot {
            gateChainSnapshot = false
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                snapshotGate = continuation
            }
        }
        return answer
    }

    func machineTranscript(for captureID: String) async -> String? { machineTranscriptText }

    func openDraft(for captureID: String) async -> TranscriptDraft? {
        if gateOpenDraft {
            gateOpenDraft = false
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                openDraftGate = continuation
            }
        }
        return draftOnDisk
    }

    /// What `editorSeedText` answers. `nil` means the snapshot's current text, which is what
    /// the real store answers for an entry with no marks.
    var seedText: String?

    /// Makes `editorSeedText` answer `nil`: the second read failing after the snapshot.
    var seedReadFails = false

    func editorSeedText(for captureID: String) async -> String? {
        seedReadFails ? nil : (seedText ?? snapshot.currentText)
    }

    /// The `structured` argument of each write attempt, in the same order as `writeDraftCalls`.
    private(set) var writeDraftStructured: [Bool] = []

    func writeDraft(captureID: String, text: String, now: Date, structured: Bool) async throws {
        writeDraftCalls.append(text)
        writeDraftStructured.append(structured)
        if let writeDraftError { throw writeDraftError }
        draftOnDisk = TranscriptDraft(captureID: captureID,
                                      parentID: draftOnDisk?.parentID ?? snapshot.currentRevisionID,
                                      basedOnMachineID: draftOnDisk?.basedOnMachineID,
                                      openedAt: draftOnDisk?.openedAt ?? now,
                                      lastWriteAt: now, text: text,
                                      structured: structured ? true : draftOnDisk?.structured)
    }

    @discardableResult
    func closeDraft(captureID: String, reason: DraftCloseReason, now: Date) async throws -> String? {
        closeDraftCalls.append(reason)
        if gateCloseDraft {
            gateCloseDraft = false
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                closeGate = continuation
            }
        }
        if let closeDraftError { throw closeDraftError }
        let hadDraft = draftOnDisk != nil
        draftOnDisk = nil
        return hadDraft ? "minted" : nil
    }
}
