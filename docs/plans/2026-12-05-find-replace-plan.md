# Find and Replace Across Transcripts (#219) Implementation Plan

> **Superseded 2026-12-15** (owner, after the build 36 smoke). The separate screen, the ticks and the remembered corrections are gone. What ships is Fix a Name: a sheet over Search with a read-only preview and one Replace for the whole library. The matcher and the guarded write below are still current.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix a recurring mis-transcription across every entry in one pass, with a per-hit preview first, and remember the correction so later transcripts are offered the same fix.

**Architecture:** A pure matcher (`ReplacementFinder`) finds whole-word hits in a transcript's current text. A `BulkReplacer` applies the ticked hits to one entry at a time through the SAME draft path the transcript editor uses (`writeDraft` then `closeDraft`), so each changed entry gets one ordinary `userEdit` revision. A small JSON file holds remembered corrections; the Find and Replace screen counts their pending hits each time it opens. Nothing is ever replaced without the owner pressing Replace on a preview.

**Tech Stack:** Swift 6 strict concurrency, SwiftUI, XCTest. No new dependency.

**Spec:** the Design section below. There is no separate design doc; the owner said to dive in (2026-12-05), so every choice in Design is the planner's call unless marked "owner".

## Design

- Owner: global find and replace for things like a mistyped name; an easy way to see what will be replaced before it happens; ideally it learns the spelling.
- "Learns" means OFFERED, never automatic: a remembered correction shows a count of new hits and leads to the same preview. (Planner's pick; owner said go.)
- Matching is whole-word and case-insensitive, diacritic-sensitive. "Elen" matches "elen" and "Elen's", never "Helena". A word boundary is any character that is not a letter or a number, or the start or end of the text.
- A hit that already sits inside an exact (case-sensitive) occurrence of the replacement is not a hit. That one rule makes "ellen" to "Ellen" skip text that already reads "Ellen", and stops "Mary" to "Mary Ann" from matching again after it has run.
- The text searched is `EntryChainSnapshot.currentText`. Only entries whose `editability` is `.editable` and that have no open draft can be changed. Trashed entries are not scanned. Other read-only entries with hits are listed as "cannot be changed".
- An entry whose current revision changed between preview and Replace is skipped and reported, never overwritten.
- Each changed entry gets one `userEdit` revision closed with the new reason `bulkReplace`. The earlier text stays in the entry's revision history. History can restore the machine transcript only; for an entry that had hand edits, the way back is the reverse replace, through the same preview. There is no bulk undo.
- Remembered corrections live in `corrections.json` at the container root. Local to the device. Not synced.
- Entry point: a "Find and Replace" row at the top of the Search screen, pushed onto the detail path. No new sidebar place.
- Out of scope: recognizer biasing (#38), syncing the corrections list, bulk undo, regular expressions, a notification outside the Search screen.
- T8 (final pass before editing, not built) must lock bulk replace the same way it locks the editor. Because this feature reads `editability` and writes through the draft path, a lock added there covers it. Say so in the T8 design when it is written.

## Global Constraints

- Work on branch `feat/219-find-replace`. Never commit to `main`.
- After adding any new source or test file, run `xcodegen generate` before building. A suite that runs green at the old test count means the new file was not picked up.
- Unit test command (one line, Bash `timeout: 600000`, foreground, never backgrounded). Derived data goes inside the checkout, never under `/tmp`:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' -derivedDataPath .superpowers/dd CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" test -only-testing:RaconteTests/<ClassName>`
  Never `CODE_SIGNING_ALLOWED=NO`. The final task runs the whole unit suite without `-only-testing`.
- The unit-test host is the real Mac app over the owner's real container. No test may read or write the real container: every store under test takes a temp directory. Nothing in this feature may create a file at app launch; `corrections.json` is created only by an explicit save.
- Never read the exit status through `head` or `tail`. Check `** TEST SUCCEEDED **` and the `Executed N tests` line.
- Test fixtures use real ULIDs (`ULID.make()`), never ids like "E1". When two things are minted under an injected clock, advance the clock between them.
- Every new test is watched failing first for the right reason. Where a step says "prove RED", run the test before the implementation exists (or with the named line stubbed) and paste the failure line into the task report.
- New SwiftUI screens are paper screens: every `Text` states a `TypeRole` (`Raconte/App/TypeScale.swift`); no bare text style, no size literal. Add each new view file to the paper-file list in `RaconteTests/TypeScaleTests.swift`.
- `.sheet` and `.alert` attach to the screen's outer view, never to a `Section`.
- Logging the owner will read back uses `.notice`. Never log transcript text or the find or replacement strings.
- UI tests run on the simulator only, reach places through `openPlace(app, "sidebar.…")`, scroll until found, and never read the pasteboard. Command: `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:RaconteUITests/<ClassName>` with `timeout: 600000`. Subagents never create or delete simulators.
- Docs and comments: plain and terse. Reader-facing strings are full sentences without issue numbers.

## Review Focus

1. The find text inside a longer word ("Elen" in "Helena") is left alone. Task 1.
2. The replacement contains the find text ("Mary" to "Mary Ann"); a second run finds nothing to do. Task 1.
3. An entry edited or synced between preview and Replace is skipped, not overwritten. Task 3.
4. An entry with an open draft (the owner is mid-edit on it) is skipped, and its draft is untouched. Task 3.
5. A corrupt `corrections.json` neither crashes the screen nor is silently overwritten. Task 2.

---

### Task 1: ReplacementFinder (pure matcher)

**Files:**
- Create: `Raconte/Replace/ReplacementFinder.swift`
- Test: `RaconteTests/ReplacementFinderTests.swift`

**Interfaces:**
- Produces:

```swift
struct ReplacementHit: Sendable, Equatable, Identifiable {
    let id: Int                 // ordinal within the text, from 0, in document order
    let utf16Range: Range<Int>  // offsets into text.utf16
    let before: String          // up to 40 characters of context, newlines as spaces
    let match: String           // the text as it stands
    let after: String           // up to 40 characters
}
enum ReplacementFinder {
    static func hits(in text: String, find: String, replacement: String) -> [ReplacementHit]
    static func apply(to text: String, hits: [ReplacementHit], replacement: String) -> String
}
```

`find` is trimmed of whitespace and newlines first; an empty `find` yields `[]`. `apply` replaces from the last hit backwards so earlier offsets stay valid, and returns `text` unchanged for `[]`.

- [ ] **Step 1: Write the failing tests** in `ReplacementFinderTests`:

```swift
func testWholeWordCaseInsensitive() {
    let hits = ReplacementFinder.hits(in: "Elen came. elen left. Helena stayed. Elen's hat.", find: "Elen", replacement: "Ellen")
    XCTAssertEqual(hits.map(\.match), ["Elen", "elen", "Elen"])
    XCTAssertEqual(hits.map(\.id), [0, 1, 2])
}
func testFindInsideLongerWordIsNotAHit() {
    XCTAssertEqual(ReplacementFinder.hits(in: "Helena Elena Elenor", find: "Elen", replacement: "Ellen"), [])
}
func testDiacriticSensitive() {
    XCTAssertEqual(ReplacementFinder.hits(in: "José and Jose", find: "Jose", replacement: "José").map(\.match), ["Jose"])
}
func testCaseOnlyCorrectionSkipsTextAlreadyRight() {
    XCTAssertEqual(ReplacementFinder.hits(in: "Ellen and ellen", find: "ellen", replacement: "Ellen").map(\.match), ["ellen"])
}
func testReplacementContainingFindIsStableOnSecondRun() {
    let once = ReplacementFinder.apply(to: "Mary sang. Mary Ann sang.",
        hits: ReplacementFinder.hits(in: "Mary sang. Mary Ann sang.", find: "Mary", replacement: "Mary Ann"), replacement: "Mary Ann")
    XCTAssertEqual(once, "Mary Ann sang. Mary Ann sang.")
    XCTAssertEqual(ReplacementFinder.hits(in: once, find: "Mary", replacement: "Mary Ann"), [])
}
func testMultiWordFind() {
    XCTAssertEqual(ReplacementFinder.hits(in: "saw el len today", find: "el len", replacement: "Ellen").count, 1)
}
func testApplyOnlyTouchesChosenHits() {
    let text = "LN: Elen.\n\nBN: elen, Elen?"
    let hits = ReplacementFinder.hits(in: text, find: "Elen", replacement: "Ellen")
    XCTAssertEqual(ReplacementFinder.apply(to: text, hits: [hits[0], hits[2]], replacement: "Ellen"), "LN: Ellen.\n\nBN: elen, Ellen?")
}
func testEmptyAndWhitespaceFind() {
    XCTAssertEqual(ReplacementFinder.hits(in: "anything", find: "  \n", replacement: "x"), [])
}
func testContextIsBoundedAndSingleLine() {
    let text = String(repeating: "a ", count: 60) + "Elen\nnext line " + String(repeating: "b ", count: 60)
    let hit = ReplacementFinder.hits(in: text, find: "Elen", replacement: "Ellen")[0]
    XCTAssertLessThanOrEqual(hit.before.count, 40); XCTAssertLessThanOrEqual(hit.after.count, 40)
    XCTAssertFalse(hit.after.contains("\n")); XCTAssertTrue(hit.after.hasPrefix(" next line"))
}
func testEmojiAndCombiningTextKeepOffsetsValid() {
    let text = "👩‍👩‍👧 Elen 🇰🇪 Elen"
    let hits = ReplacementFinder.hits(in: text, find: "Elen", replacement: "Ellen")
    XCTAssertEqual(ReplacementFinder.apply(to: text, hits: hits, replacement: "Ellen"), "👩‍👩‍👧 Ellen 🇰🇪 Ellen")
}
```

- [ ] **Step 2: Prove RED.** `xcodegen generate`, then run `-only-testing:RaconteTests/ReplacementFinderTests` with `hits` returning `[]` and `apply` returning `text`. Expected: every test except `testFindInsideLongerWordIsNotAHit` and `testEmptyAndWhitespaceFind` fails on its assertion. Those two cannot fail against the stub; prove them separately by temporarily dropping the word-boundary check (first) and the trim (second) once the real body exists, and report both failure lines.
- [ ] **Step 3: Implement both functions.** Search with `String.range(of:options:[.caseInsensitive], range:)` in a loop. A candidate is a hit when the characters on each side are not letters or numbers, and it does not lie inside a case-sensitive occurrence of `replacement` in `text`.
- [ ] **Step 4: Run the class.** Expected: `Executed 10 tests, with 0 failures`.
- [ ] **Step 5: Commit** `feat(#219): a whole-word matcher for find and replace`.

### Task 2: CorrectionsStore (remembered corrections)

**Files:**
- Create: `Raconte/Replace/CorrectionsStore.swift`
- Modify: `Raconte/Library/AppContainer.swift` (add `static func correctionsURL(containerRoot: URL) -> URL`, returning `containerRoot/corrections.json`, beside `searchRoot`)
- Test: `RaconteTests/CorrectionsStoreTests.swift`

**Interfaces:**
- Produces:

```swift
struct Correction: Codable, Sendable, Equatable, Identifiable {
    var id: String          // ULID
    var find: String
    var replacement: String
    var createdAt: Date
    var lastAppliedAt: Date?
}
actor CorrectionsStore {
    init(fileURL: URL)
    func all() -> [Correction]                 // newest createdAt first
    @discardableResult
    func remember(find: String, replacement: String, now: Date) throws -> Correction
    func markApplied(id: String, now: Date) throws
    func forget(id: String) throws
}
```

`remember` trims both strings, refuses an empty `find` (throws), and upserts by case-insensitive `find`: an existing entry keeps its `id` and `createdAt` and takes the new `replacement`. The file is a JSON array, written with the repo's `AtomicFile`, dates ISO 8601. A missing file reads as empty and creates nothing. A file that does not decode is moved to `corrections.corrupt-<unix seconds>.json` beside it (logged at `.notice`, no contents) and the store reads as empty.

- [ ] **Step 1: Write the failing tests** (each over a fresh temp directory; the clock is a value the test advances):
  - `testMissingFileIsEmptyAndCreatesNothing`: `all()` is `[]` and no file exists afterwards.
  - `testRememberPersistsAcrossInstances`: remember "Elen" to "Ellen"; a second `CorrectionsStore` on the same URL returns one correction with those strings.
  - `testRememberUpsertsByCaseInsensitiveFind`: remember "Elen" to "Ellen", advance the clock, remember "elen" to "Ellyn"; `all().count == 1`, `replacement == "Ellyn"`, `id` and `createdAt` unchanged.
  - `testTwoCorrectionsNewestFirst`: remember A, advance the clock one second, remember B; order is `[B, A]`.
  - `testEmptyFindThrowsAndWritesNothing`.
  - `testMarkAppliedSetsDate` and `testForgetRemovesOnlyThatOne` (two corrections present, one survives).
  - `testCorruptFileIsMovedAsideNotOverwritten`: write `not json` to the URL; `all()` is `[]`; exactly one sibling file whose name starts `corrections.corrupt-` exists and its contents are `not json`; a following `remember` succeeds and the corrupt copy is still there.
- [ ] **Step 2: Prove RED** against a stub whose methods return empty or do nothing; report the failure lines. `testMissingFileIsEmptyAndCreatesNothing` cannot fail against that stub: prove it by making `all()` temporarily create the file.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the class.** Expected: `Executed 8 tests, with 0 failures`.
- [ ] **Step 5: Commit** `feat(#219): remembered corrections, one JSON file`.

### Task 3: BulkReplacer (the write path)

**Files:**
- Create: `Raconte/Replace/BulkReplacer.swift`
- Modify: `Raconte/Transcription/TranscriptRevision.swift` (add `case bulkReplace` to `DraftCloseReason`; fix every switch the compiler then flags; where a reason is shown to the owner, the label is "Find and replace")
- Test: `RaconteTests/BulkReplacerTests.swift`, `RaconteTests/BulkReplacerStoreIntegrationTests.swift`

**Interfaces:**
- Consumes: `ReplacementFinder`, `ReplacementHit` (Task 1); `TranscriptEditorStore` (`Raconte/Library/TranscriptEditorModel.swift`): `chainSnapshot(for:)`, `openDraft(for:)`, `writeDraft(captureID:text:now:)`, `closeDraft(captureID:reason:now:)`.
- Produces:

```swift
struct EntryReplacement: Sendable, Equatable {
    let captureID: String
    let revisionID: String          // snapshot.currentRevisionID when previewed
    let text: String                // snapshot.currentText when previewed
    let hits: [ReplacementHit]      // only the ticked ones
}
enum ReplaceOutcome: Sendable, Equatable {
    case replaced(count: Int)
    case skippedChanged             // current revision is no longer the previewed one
    case skippedBeingEdited         // an open draft exists
    case skippedReadOnly
    case failed(String)
}
@MainActor
enum BulkReplacer {
    static func apply(_ entries: [EntryReplacement], replacement: String,
                      store: any TranscriptEditorStore, now: () -> Date) async -> [(captureID: String, outcome: ReplaceOutcome)]
}
```

Per entry, in order, sequentially: an entry with no ticked hits is left out of the result. Take a fresh `chainSnapshot`. Not `.editable` gives `skippedReadOnly`. `snapshot.openDraft != nil` or `store.openDraft(for:) != nil` gives `skippedBeingEdited`, with no write. `snapshot.currentRevisionID != revisionID` gives `skippedChanged`. Otherwise `writeDraft` with `ReplacementFinder.apply(to: text, hits:, replacement:)`, then `closeDraft(reason: .bulkReplace)`. A throw from either gives `.failed(error.localizedDescription)` and the loop carries on with the next entry.

- [ ] **Step 1: Write the failing unit tests** in `BulkReplacerTests`, against a fake `TranscriptEditorStore` that records every call and can be told per capture id: its snapshot, an open draft, and a throw from `writeDraft` or `closeDraft`. Two entries in every test, so "the loop carries on" is always exercised:
  - `testReplacesAndClosesWithBulkReplaceReason`: both entries `.replaced`; the fake saw `writeDraft` with the expected new text and `closeDraft` with `.bulkReplace` for each, in that order.
  - `testChangedSincePreviewIsSkippedAndNotWritten`: entry one's fresh snapshot has a different `currentRevisionID`; outcome `skippedChanged`; the fake saw no `writeDraft` for it; entry two is `.replaced`.
  - `testOpenDraftIsSkippedAndNotWritten`: same shape, `skippedBeingEdited`.
  - `testReadOnlyIsSkipped`: fresh snapshot `.readOnlyTrashed`; `skippedReadOnly`; no write.
  - `testWriteFailureIsReportedAndLoopContinues`: entry one's `writeDraft` throws; `.failed`; entry two `.replaced`.
  - `testEntryWithNoTickedHitsIsLeftOut`: result has one element.
- [ ] **Step 2: Write the failing integration test** in `BulkReplacerStoreIntegrationTests`, over a real `TranscriptRevisionStore` in a temp captures root. Read how `TranscriptEditorModelTests` or `TranscriptRevisionStoreTests` build a store with a promoted machine revision and reuse that fixture helper. One test, `testBulkReplaceMintsOneRevertibleUserEdit`: a capture whose current text is "Elen came. Elen left."; preview with `ReplacementFinder`; apply both hits through a thin `TranscriptEditorStore` adapter over the real store (test-local); then assert, by reloading the chain from disk: current text is "Ellen came. Ellen left."; the chain has exactly one more revision than before; the new revision's `source == .userEdit` and `closedBy == .bulkReplace`; no `draft.json` remains; and `store.revert(captureID:toRevisionID:now:)` to the previous revision restores "Elen came. Elen left.".
- [ ] **Step 3: Prove RED.** Run both classes with `apply` returning `[]`. Report the failure lines. Then, with the real body in place, delete the `currentRevisionID` comparison and confirm `testChangedSincePreviewIsSkippedAndNotWritten` fails; restore it.
- [ ] **Step 4: Implement**, including the `DraftCloseReason` case.
- [ ] **Step 5: Run** both new classes plus `TranscriptRevisionStoreTests`, `TranscriptEditorModelTests` and any test class that mentions `DraftCloseReason` or `closedBy` (grep `RaconteTests`). Expected: all pass.
- [ ] **Step 6: Commit** `feat(#219): bulk replace writes one edit revision per entry`.

### Task 4: ReplaceScreenModel

**Files:**
- Create: `Raconte/Replace/ReplaceScreenModel.swift`
- Test: `RaconteTests/ReplaceScreenModelTests.swift`

**Interfaces:**
- Consumes: Tasks 1 to 3; `EntryListItem`, `LibraryScreenModel.allEntries`.
- Produces:

```swift
@MainActor
protocol ReplaceLibrary: TranscriptEditorStore {
    var replaceableEntries: [EntryListItem] { get }   // not trashed
}
@MainActor @Observable
final class ReplaceScreenModel {
    struct EntryPreview: Identifiable, Equatable {
        let id: String                    // captureID
        let item: EntryListItem
        let revisionID: String
        let text: String
        let hits: [ReplacementHit]
        var unticked: Set<Int>            // hit ids
        let blocked: ReplaceOutcome?      // .skippedReadOnly or .skippedBeingEdited, else nil
    }
    struct Summary: Equatable {
        var replacedHits: Int; var replacedEntries: Int
        var skipped: [(captureID: String, outcome: ReplaceOutcome)]   // Equatable by hand
    }
    struct Pending: Equatable { var hits: Int; var entries: Int }
    enum Phase: Equatable { case idle, scanning, previewing, applying, done(Summary) }

    init(library: any ReplaceLibrary, corrections: CorrectionsStore, clock: @escaping () -> Date = Date.init)
    var find: String
    var replacement: String
    var remember: Bool                    // starts true
    private(set) var phase: Phase
    private(set) var previews: [EntryPreview]
    private(set) var corrections: [Correction]
    private(set) var pending: [String: Pending]     // by Correction.id; absent means zero
    var pendingTotal: Int { get }                   // sum of pending hits
    var tickedHitCount: Int { get }
    var tickedEntryCount: Int { get }
    var canReplace: Bool { get }                    // .previewing, replacement not blank, tickedHitCount > 0

    func arrived() async                            // load corrections, recount pending
    func preview() async                            // scan with find and replacement
    func setTicked(_ ticked: Bool, hit: Int, in captureID: String)
    func setAllTicked(_ ticked: Bool, in captureID: String)
    func replace() async
    func use(_ correction: Correction) async        // fills both fields, runs preview
    func forget(_ correction: Correction) async
}
```

Behaviour: `preview()` takes one `chainSnapshot` per `replaceableEntries` item, keeps entries with at least one hit, ordered as `replaceableEntries` is. Editing `find` or `replacement` after a preview returns the phase to `.idle` and clears `previews`, so a preview can never describe different strings from the ones about to be applied. `replace()` runs `BulkReplacer.apply` over the unblocked previews' ticked hits; then, if `remember` is on and at least one hit was replaced, `corrections.remember(...)` and `markApplied`; then `arrived()` again; then `.done(summary)`. A second scan is superseded by a later one (generation counter, as `SearchScreenModel.supersede` does). Pending counts use the same scan, once per `arrived()`, counting hits only in entries that are `.editable` with no open draft.

- [ ] **Step 1: Write the failing tests**, with a fake `ReplaceLibrary` (three entries: two editable containing the misspelling, one `.readOnlyMetadataUnreadable` containing it; a fourth editable entry without it) and a real `CorrectionsStore` in a temp directory:
  - `testPreviewListsOnlyEntriesWithHitsInLibraryOrder`: three previews; the read-only one has `blocked == .skippedReadOnly`; the fourth entry is absent.
  - `testUntickingAHitLowersCountsAndIsNotReplaced`: untick one hit; `tickedHitCount` drops by one; after `replace()` the fake saw new text with that occurrence unchanged.
  - `testEditingFindAfterPreviewClearsIt`: phase `.idle`, `previews` empty, `canReplace` false.
  - `testReplaceRemembersCorrectionWhenOn` and `testReplaceDoesNotRememberWhenOff`.
  - `testReplaceWithNothingReplacedRemembersNothing`: every hit unticked is impossible through `canReplace`, so drive it with both editable entries changed since preview; `corrections` stays empty and the summary lists two `skippedChanged`.
  - `testPendingCountsPerCorrection`: two remembered corrections, one with hits in two entries (three hits), one with none; `pending` has exactly one key with `Pending(hits: 3, entries: 2)`; `pendingTotal == 3`. The read-only entry's hits are not counted.
  - `testUseFillsFieldsAndPreviews`.
  - `testSummaryCountsOnlyReplaced`: one entry replaced (two hits), one skipped; `Summary(replacedHits: 2, replacedEntries: 1, …)`.
  - `testBlankReplacementCannotReplace`.
- [ ] **Step 2: Prove RED** with every method body empty; report failure lines.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the class.** Expected: `Executed 10 tests, with 0 failures`.
- [ ] **Step 5: Commit** `feat(#219): the find and replace screen model`.

### Task 5: The screen, routing and wiring

**Files:**
- Create: `Raconte/Replace/UI/FindReplaceView.swift`
- Modify: `Raconte/Library/LibraryScreenModel.swift` (conform to `ReplaceLibrary`; `replaceableEntries` returns `allEntries`, which excludes trashed entries — confirm by reading its doc comment, and filter if it does not)
- Modify: `Raconte/Library/UI/LibraryView.swift` (add `case findReplace` to `LibraryDestination`)
- Modify: `Raconte/App/ContentView.swift` (destination switch builds `FindReplaceView(model: services.replaceScreen, router: services.router)`, tinted and paper-backed like its neighbours)
- Modify: `Raconte/App/RaconteApp.swift` (`AppServices` gains `let replaceScreen: ReplaceScreenModel`, built from `library` and `CorrectionsStore(fileURL: AppContainer.correctionsURL(containerRoot:))`. Constructing the store touches no disk.)
- Modify: `Raconte/Search/UI/SearchView.swift` (first row of the list, shown whether or not there is a query)
- Modify: `RaconteTests/TypeScaleTests.swift` (paper-file list gains `FindReplaceView.swift`; update the count in any comment or assertion that states it, and the "fifteen paper files" phrase in `CLAUDE.md`)
- Modify: `Raconte/Capture/Debug/UITestSupport.swift` only if a transcript fixture with a chosen body does not already exist; read how `SearchUITests` seeds its entries first and reuse it
- Test: `RaconteUITests/FindReplaceUITests.swift`

**Interfaces:**
- Consumes: `ReplaceScreenModel` (Task 4), `LibraryDestination`, `AppRouter.detailPath`.
- Produces: accessibility identifiers `search.replace`, `search.replace.pending`, `replace.find`, `replace.with`, `replace.remember`, `replace.preview`, `replace.entry.<captureID>`, `replace.hit.<captureID>.<hitID>`, `replace.apply`, `replace.summary`, `replace.correction.<id>`.

Screen, top to bottom, in one `Form` or `List`:

```
Find and Replace
  Find          [ Elen            ]
  Replace with  [ Ellen           ]
  Remember this correction   (on)
  [ Preview ]

  3 of 4 places in 2 entries                       <- after Preview
  12 March 2024 · Kitchen journal        (all on)
    ✓ …and then Elen said she would come…
    ✓ …asked elen about the garden…
  2 June 2025 · Unfiled
    ☐ …a town called Elen in the north…
    ✓ …Elen's letter arrived…
  Cannot be changed: 1 entry (its details could not be read)

  [ Replace 3 in 2 entries ]

Remembered corrections
  Elen → Ellen                         2 to review
  Jon → John
```

- The Search row reads "Find and Replace"; when `pendingTotal > 0` it carries trailing text "N to review" (`search.replace.pending`). Search calls `await model.arrived()` from a `.task` on that row.
- Each hit row is a `Toggle` showing `before`, the match struck through, the replacement in the accent ink, then `after`. It carries an accessibility label reading "Replace <match> with <replacement>: <before><match><after>".
- Tapping an entry header pushes `.entry(captureID, highlight: SearchHighlight(terms: …))` with the find text's lowercased words.
- After Replace, the preview is replaced by the summary (`replace.summary`): "Replaced 3 in 2 entries." and, when anything was skipped, one line per reason with a count: "Changed since the preview", "Being edited", "Cannot be changed", "Could not be saved". Then "Each entry keeps its earlier text in its revision history. To undo, replace the other way round."
- A remembered correction row: tap runs `use`; swipe to delete (and a context-menu Delete on the Mac) runs `forget`.
- The screen holds nothing unsaved that a pop could lose: the model lives on `AppServices`, and Replace is one explicit action.
- No `Image` inside a `Menu` label. `Toggle`s in UI tests are tapped near the trailing edge (`coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))`).

- [ ] **Step 1: Write the failing UI test class** `FindReplaceUITests`, two entries seeded with transcripts "Elen came by. Elen stayed." and "A note for Elen.":
  - `testPreviewUntickReplaceAndRemember`: `openPlace(app, "sidebar.search")`; tap `search.replace`; type "Elen" and "Ellen"; tap Preview; assert three `replace.hit.` toggles exist; untick the first; assert `replace.apply` label contains "2"; tap it; assert `replace.summary` contains "Replaced 2 in 2 entries"; open the first entry from the library and assert `detail.transcript.text` label contains "Elen came by. Ellen stayed."; return to Search, tap `search.replace`, assert one `replace.correction.` row exists and `search.replace.pending` read "1 to review" on the way in.
  - `testNoMatchesSaysSo`: type a find that occurs nowhere; Preview; assert a row with identifier `replace.preview` reading "No matches".
- [ ] **Step 2: Prove RED**: run the class before the view exists (the `search.replace` tap fails to find its row). Report the failure line.
- [ ] **Step 3: Implement** view, routing, wiring and the Search row. `xcodegen generate`.
- [ ] **Step 4: Run** `FindReplaceUITests` and `SearchUITests` on the simulator, then unit classes `TypeScaleTests` and any `*SourceTests` class that scans `SearchView.swift` or `ContentView.swift` (grep `RaconteTests` for those file names). Expected: all pass.
- [ ] **Step 5: iOS compile check**: `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'generic/platform=iOS' CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build`. Expected: `** BUILD SUCCEEDED **`.
- [ ] **Step 6: Commit** `feat(#219): the find and replace screen, reached from Search`.

### Task 6: Whole suite, docs, PR

**Files:**
- Modify: `docs/overview.md` (a short "Find and replace" section: what it changes, that it is offered and never automatic, where the corrections file lives, that it is device-local)
- Modify: `CLAUDE.md` (State: one line; Next steps: owner smoke of find and replace)

- [ ] **Step 1:** Run the whole unit suite (no `-only-testing`). Read `Executed N tests` from main's latest code-carrying CI run with `gh run list --branch main` and that run's job log; the count must be the baseline plus the new tests (10 + 8 + 7 + 10, adjusted for what was actually written), with 0 failures.
- [ ] **Step 2:** Grep `Raconte RaconteTests RaconteUITests` for every identifier this plan names and confirm each is defined once and used. Grep for `fifteen` and for any stale count of paper files.
- [ ] **Step 3:** Write the docs. Commit `docs(#219): find and replace in the overview and the state`.
- [ ] **Step 4:** Push the branch and open a PR with `gh pr create --body-file`. The body says what changed, how it was verified (counts), and what the owner smoke is. It does not contain a closing keyword next to the issue number; the issue closes after the owner smoke. End at the open PR. Do not merge.
