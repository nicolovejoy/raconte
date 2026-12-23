# Editor Structure Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The transcript editor shows paragraphs and voice switches as editable text, and an
edit saved from it carries its own structure.

**Architecture:** A pure `TextStructure` type converts between paragraphs and editor text
(blank line = paragraph, `LN:` / `BN:` at a paragraph start = voice). A revision saved from
structured text is flagged `textStructure: 1`; for a flagged revision the reading view parses
the text and never reads `markers.jsonl`. Unflagged revisions read exactly as today.

**Tech Stack:** Swift 6 strict concurrency, SwiftUI, XCTest. No new dependency.

**Spec:** this document's "Spec" section. Owner rulings, 2026-12-22:
- A voice switch is a tag at the start of a paragraph, and a switch always starts a paragraph.
- Voices are marked in the editor and nowhere else. The Mark voices screen goes away.
- TestFlight waits for this.

This is step one of three. Step two (start an entry by typing) and step three (record into an
existing entry) get their own plans. Both rely on the rule made here: an entry whose current
revision is flagged takes no structure from audio.

## Spec

### Editor text format

- Paragraphs are separated by one or more blank lines. A blank line is a line holding only
  spaces and tabs. A single newline stays inside its paragraph.
- A paragraph may begin with a voice tag: exactly `LN:` or `BN:` (upper case, colon), after
  optional leading spaces or tabs, followed by whitespace or the end of the paragraph. `LN`
  is voice id `ln` (`StructureMarker.Voice.littleNico`), `BN` is `bn`.
- The tag and the whitespace after it are not part of the paragraph's text.
- A paragraph with no tag has the voice of the paragraph before it. The first paragraph with
  no tag has no voice (`nil`).
- A paragraph that is only a tag is dropped, and its voice still carries to the next one.
- Anything else that looks like a tag (`PS:`, `ln:`, `LN:` mid-paragraph) is ordinary text.
- The tags are fixed. A journal's own voice labels (`voiceLabels`) do not change them.

### Building editor text from paragraphs

- Each paragraph's text is trimmed of leading and trailing whitespace and newlines; empty ones
  are dropped.
- Paragraphs are joined with `"\n\n"`.
- A paragraph gets a tag (`"LN: "` or `"BN: "`) when its voice is `ln` or `bn` AND differs
  from the previous kept paragraph's voice (the first paragraph compares against `nil`).
- A voice that is `nil` or any other string emits no tag.

### Storage

- `TranscriptRevision` gains `textStructure: Int?`. `1` means "this revision's structure is
  in its text". Absent means today's behaviour. Lenient decode, `encodeIfPresent`.
- `TranscriptDraft` gains `structured: Bool?`. Lenient decode, `encodeIfPresent`.
- The tags and blank lines are stored literally in the span text. `TranscriptChain.plainText`
  of a flagged revision is the editor text, byte for byte. `TranscriptSplice` is not changed.
- A revision minted by `closeDraft` is flagged when the draft is `structured == true` OR the
  draft's parent revision is flagged. (Fix a Name writes unstructured drafts; on a flagged
  parent the result stays flagged, on an unflagged parent it stays unflagged.)
- `TranscriptMerge.accept` and `.decline` copy `current.textStructure` to the revision they
  mint. `.revert` to a machine revision mints an unflagged revision, so the original marks
  apply again.
- `markers.jsonl` is never written or changed by any of this.

### Reading

- `EntryTranscriptLoader.load`, `.compute` branch: when `current.textStructure != nil`,
  `paragraphs` is `TextStructure.paragraphs(fromText: plainText)` (`nil` when that is empty)
  and the marker log is not read. Otherwise unchanged.
- The library row snippet of a flagged revision does not show the tags.

### Editor

- With no open draft, the editor opens on: the current text when the current revision is
  flagged; otherwise `TextStructure.editorText` of the reading view's paragraphs; otherwise
  (no paragraphs) the current text.
- A session is structured when it opened with no draft or with a `structured == true` draft.
  A structured session writes `structured: true` drafts. A session that resumed an
  unstructured draft writes unstructured drafts (its text never had the marks in it).
- Opening the editor and leaving without typing writes no draft and mints no revision.
- One line of help above the text, exact copy:
  `A blank line starts a paragraph. LN: or BN: at the start of a paragraph sets the voice.`

### Removed

- The Mark voices row, its route, `VoiceMarkingView`, `VoiceMarkingModel`, `VoiceMarkingPlan`,
  `EntryTranscript.voiceMarkingLayout`, and their unit and UI tests. `MarkerCorrectionWriter`
  goes too if nothing else calls it. READING correction kinds (`MarkerCorrections`) stays:
  logs on disk contain them.

## Global Constraints

- Swift 6 strict concurrency. `TextStructure` is pure: no I/O, no actor, no clock.
- Paper screens take a `TypeRole`, never a bare text style or size literal.
- Never hand a pushed screen a closure that captures the screen underneath it.
- New source or test file: run `xcodegen generate`, and check the executed test count went up.
- Unit tests, from the repo root, with `timeout: 600000` and `-derivedDataPath` inside the
  checkout (`.superpowers/dd`): the macOS test command in `CLAUDE.md`. The owner's Mac app
  must be closed first.
- UI tests run on the iOS simulator only, split by class with `-only-testing:`, foreground.
- Test fixtures use real ULIDs (`ULID.make()`), never `"R0"`.
- Old builds (TestFlight build 40) ignore `textStructure` and will show a flagged revision
  with its tags as plain text plus the old marks. Accepted: single user, one upload fixes it.

## Review Focus

1. A draft left on disk by the OLD editor (flat text, no `structured` key) is resumed by the
   new editor: the session must stay unstructured, so saving does not flag the revision and
   the entry keeps its marks. Test in Task 4.
2. Fix a Name on a flagged entry: the result is still flagged and its tags survive. Test in
   Task 2.
3. A paragraph whose real text begins with something tag-like (`PS: call her`, `ln: x`):
   stays text, no voice. Test in Task 1.
4. Windows line endings and blank lines holding spaces (`"a\r\n \r\nb"`): two paragraphs.
   Test in Task 1.
5. An entry with marks that is opened, has one character typed and deleted, and is closed:
   whatever is minted reads back as the same paragraphs and voices the reading view showed
   before. Test in Task 4.

---

### Task 1: `TextStructure`

**Files:**
- Create: `Raconte/Library/TextStructure.swift`
- Test: `RaconteTests/TextStructureTests.swift`

**Interfaces:**
- Produces:
  - `enum TextStructure`
  - `static func paragraphs(fromText text: String) -> [TranscriptAttribution.Paragraph]`
    (`hasApproximateBoundary: false`, `spanRange: nil`)
  - `static func editorText(from paragraphs: [TranscriptAttribution.Paragraph]) -> String`
  - `static func strippingTags(_ text: String) -> String` — the text with every
    paragraph-start tag removed, paragraph separators left as they were.

- [ ] **Step 1: Write the failing tests**

```swift
func testBlankLineSplitsAndTagSetsVoice() {
    let p = TextStructure.paragraphs(fromText: "LN: Hi there.\n\nStill me.\n\nBN: Now me.")
    XCTAssertEqual(p.map(\.voice), ["ln", "ln", "bn"])
    XCTAssertEqual(p.map(\.text), ["Hi there.", "Still me.", "Now me."])
}
func testFirstUntaggedParagraphHasNoVoice() {
    XCTAssertEqual(TextStructure.paragraphs(fromText: "One.\n\nBN: Two.").map(\.voice), [nil, "bn"])
}
func testSingleNewlineStaysInsideTheParagraph() {
    XCTAssertEqual(TextStructure.paragraphs(fromText: "a\nb\n\nc").map(\.text), ["a\nb", "c"])
}
func testTagLookalikesAreText() {
    let p = TextStructure.paragraphs(fromText: "PS: call her\n\nln: x\n\nSaid LN: no\n\nLN:x")
    XCTAssertEqual(p.map(\.voice), [nil, nil, nil, nil])
    XCTAssertEqual(p.map(\.text), ["PS: call her", "ln: x", "Said LN: no", "LN:x"])
}
func testBareTagParagraphIsDroppedAndItsVoiceCarries() {
    let p = TextStructure.paragraphs(fromText: "LN:\n\nHello")
    XCTAssertEqual(p.map(\.voice), ["ln"])
    XCTAssertEqual(p.map(\.text), ["Hello"])
}
func testCRLFAndSpaceOnlyBlankLines() {
    XCTAssertEqual(TextStructure.paragraphs(fromText: "a\r\n \t\r\nb").map(\.text), ["a", "b"])
}
func testEmptyTextHasNoParagraphs() {
    XCTAssertTrue(TextStructure.paragraphs(fromText: " \n\n ").isEmpty)
}
func testEditorTextTagsOnlyOnChange() {
    let p = [para("ln", "A"), para("ln", "B"), para("bn", "C"), para(nil, "D"), para("zz", "E")]
    XCTAssertEqual(TextStructure.editorText(from: p), "LN: A\n\nB\n\nBN: C\n\nD\n\nE")
}
func testEditorTextTrimsAndDropsEmpty() {
    XCTAssertEqual(TextStructure.editorText(from: [para(nil, "\n A \n"), para(nil, "  "), para(nil, "B")]),
                   "A\n\nB")
}
func testRoundTrip() {
    let p = [para(nil, "A\nA2"), para("bn", "B"), para("bn", "C"), para("ln", "D")]
    XCTAssertEqual(TextStructure.paragraphs(fromText: TextStructure.editorText(from: p)), p)
}
func testStrippingTags() {
    XCTAssertEqual(TextStructure.strippingTags("LN: A\n\nB\n\nBN: C"), "A\n\nB\n\nC")
    XCTAssertEqual(TextStructure.strippingTags("PS: A"), "PS: A")
}
```

`para(_:_:)` is a file-private helper building a `Paragraph` with
`hasApproximateBoundary: false`.

- [ ] **Step 2:** `xcodegen generate`, run the class, expect a compile failure
  (`cannot find 'TextStructure'`).
- [ ] **Step 3:** Implement the three functions per the Spec.
- [ ] **Step 4:** Run the class; 11 tests pass.
- [ ] **Step 5:** Commit: `feat: TextStructure, paragraphs and voices as editor text`.

### Task 2: the flag on revisions and drafts

**Files:**
- Modify: `Raconte/Transcription/TranscriptRevision.swift` (both types, their coders)
- Modify: `Raconte/Transcription/TranscriptRevisionStore.swift` (`writeDraft`, `closeDraft`,
  the head summary's snippet near line 312)
- Modify: `Raconte/Transcription/TranscriptMerge.swift` (`mint`, `accept`, `decline`)
- Test: `RaconteTests/TranscriptDraftLifecycleTests.swift`, `TranscriptRevisionStoreTests.swift`

**Interfaces:**
- Produces:
  - `TranscriptRevision.textStructure: Int?` (init parameter, default `nil`, last)
  - `TranscriptDraft.structured: Bool?` (init parameter, default `nil`, last)
  - `TranscriptRevisionStore.writeDraft(captureID:text:now:expectedParentID:structured:)`
    with `structured: Bool = false`, last parameter. Writing onto an existing draft keeps
    `structured == true` once set.

- [ ] **Step 1: Write the failing tests**
  - `testRevisionWithoutTextStructureKeyDecodesNil` and
    `testRevisionRoundTripsTextStructure` (encode a revision with `textStructure: 1`, the
    JSON has the key; one with `nil` has no such key).
  - `testDraftWithoutStructuredKeyDecodesNil`.
  - `testClosingAStructuredDraftFlagsTheRevision`: promote a machine revision, write a draft
    with `structured: true` and text `"LN: A\n\nB"`, close; the new current has
    `textStructure == 1` and `plainText == "LN: A\n\nB"`.
  - `testClosingAnUnstructuredDraftOnAnUnflaggedParentStaysUnflagged`.
  - `testClosingAnUnstructuredDraftOnAFlaggedParentStaysFlagged`: after the structured close
    above, write an unstructured draft `"LN: A\n\nC"`, close; `textStructure == 1`.
  - `testALaterUnstructuredWriteDoesNotClearAStructuredDraft`.
  - `testAcceptAndDeclineCarryTextStructureAndRevertDropsIt` (pure, on `TranscriptMerge`).
  - `testHeadSnippetOfAFlaggedRevisionHasNoTags`: flagged current `"LN: A\n\nBN: B"`,
    `validatedHead(...)?.current?.snippet == "A B"`.
- [ ] **Step 2:** Run both classes; the new tests fail to compile on the missing members.
- [ ] **Step 3:** Implement. The head snippet runs `TextStructure.strippingTags` before
  `EntrySnippet.make` only when the revision is flagged.
- [ ] **Step 4:** Run both classes; all pass.
- [ ] **Step 5:** Commit: `feat: a revision can carry its structure in its text`.

### Task 3: the reading view reads a flagged revision from its text

**Files:**
- Modify: `Raconte/Library/EntryTranscript.swift` (`EntryTranscriptLoader.load`, `.compute`)
- Test: `RaconteTests/TranscriptAttributionLoadTests.swift`

**Interfaces:**
- Consumes: `TextStructure.paragraphs(fromText:)`, `TranscriptRevision.textStructure`.

- [ ] **Step 1: Write the failing tests**
  - `testFlaggedRevisionParagraphsComeFromItsText`: capture directory with a flagged current
    `"LN: A\n\nBN: B"` and NO marker log; `load(..., attribution: .compute(sampleRate: 48000))`
    gives voices `["ln", "bn"]`, texts `["A", "B"]`.
  - `testFlaggedRevisionIgnoresTheMarkerLog`: same text, plus a `markers.jsonl` holding a
    paragraph mark and a voice mark that would cut elsewhere; result identical to the test
    above. Prove RED by running it before Step 3: it must fail with the marks applied.
  - `testFlaggedRevisionIgnoresAnUnreadableMarkerLog`: marker log is garbage bytes; same
    result.
  - `testUnflaggedRevisionStillUsesTheMarkerLog`: existing behaviour, one assertion that the
    mark cuts.
- [ ] **Step 2:** Run the class; the first three fail.
- [ ] **Step 3:** Implement the branch per the Spec.
- [ ] **Step 4:** Run the class; all pass.
- [ ] **Step 5:** Commit: `feat: the reading view takes a flagged revision's structure from its text`.

### Task 4: the editor opens on structured text

**Files:**
- Modify: `Raconte/Library/TranscriptEditorModel.swift` (`TranscriptEditorStore`, `open`,
  the flush path)
- Modify: `Raconte/Library/LibraryScreenModel.swift` (the editor passthroughs)
- Modify: `Raconte/Library/UI/TranscriptEditorView.swift` (the help line)
- Test: `RaconteTests/TranscriptEditorModelTests.swift`, `LibraryScreenModelTests.swift`

**Interfaces:**
- Consumes: Tasks 1 to 3.
- Produces:
  - `TranscriptEditorStore.editorSeedText(for captureID: String) async -> String`
  - `TranscriptEditorStore.writeDraft(captureID:text:now:structured:)` replaces the
    three-argument requirement.
  - `TranscriptEditorModel.structureHelp: String` (static, the Spec's exact copy).

- [ ] **Step 1: Write the failing tests**

  Model (fake store):
  - `testOpenWithNoDraftShowsTheSeedText`: fake seed `"LN: A\n\nB"`, snapshot
    `currentText "A B"`; after `open()`, `text == "LN: A\n\nB"`, `hasUnsavedChanges == false`.
  - `testOpenAndFinishWithoutTypingWritesNothing`: same fixture; `open()`, `done()`; the fake
    recorded zero `writeDraft` calls.
  - `testStructuredSessionWritesStructuredDrafts`: open with no draft, change text, flush;
    the recorded write has `structured == true`.
  - `testResumingAStructuredDraftStaysStructured`.
  - `testResumingAnUnstructuredDraftStaysUnstructured`: snapshot carries a draft with
    `structured == nil`; text is the draft's; a flush records `structured == false`.

  `LibraryScreenModel` (real files):
  - `testEditorSeedTextOfAFlaggedEntryIsItsText`.
  - `testEditorSeedTextOfAMarkedEntryShowsItsParagraphsAndVoices`: unflagged current plus a
    marker log with one voice mark and one paragraph mark; the seed equals
    `TextStructure.editorText(from:)` of `transcript(for:)`'s paragraphs, and contains
    `"\n\n"` and a tag.
  - `testEditorSeedTextWithNoMarksIsTheCurrentText`.
  - `testTypeAndDeleteOnAMarkedEntryKeepsItsParagraphsAndVoices` (Review Focus 5): take the
    seed, write a structured draft of `seed + "x"`, then of `seed`, close; the paragraphs
    `transcript(for:)` returns afterwards equal, in `voice` and `text`, the ones it returned
    before.
- [ ] **Step 2:** Run both classes; the new tests fail.
- [ ] **Step 3:** Implement. `editorSeedText` follows the Spec's three cases and runs off the
  main actor like `chainSnapshot`. In `open()`, the no-draft branch uses the seed and sets
  `hasUnsavedChanges = false`; the model keeps a private `sessionIsStructured`. The help
  line sits above the text with the editor's existing `notice` styling.
- [ ] **Step 4:** Run both classes, then the whole unit suite; all pass, and the executed
  count is above main's latest CI count by the tests added so far.
- [ ] **Step 5:** Commit: `feat: the editor shows paragraphs and voices as text`.

### Task 5: remove Mark voices

**Files:**
- Modify: `Raconte/Library/UI/EntryInfoSheet.swift`, `Raconte/Library/UI/EntryDetailView.swift`,
  `Raconte/Library/EntryTranscript.swift` (drop `voiceMarkingLayout`)
- Delete: `Raconte/Library/UI/VoiceMarkingView.swift`, `Raconte/Library/VoiceMarkingModel.swift`,
  `Raconte/Library/VoiceMarkingPlan.swift`, `RaconteTests/VoiceMarkingModelTests.swift`,
  `RaconteTests/VoiceMarkingPlanTests.swift`, `RaconteUITests/VoiceMarkingUITests.swift`;
  `Raconte/Capture/MarkerCorrectionWriter.swift` and its tests only if nothing else calls it.
- Modify: any other test that taps `detail.markVoicesButton`.

- [ ] **Step 1:** Add `testInfoSheetOffersNoMarkVoicesRow` to the entry screen's existing UI
  test class: open the info sheet, `detail.markVoicesButton` does not exist,
  `detail.editTranscriptButton` (or the sheet's current identifier for Edit transcript) does.
- [ ] **Step 2:** Run it on the simulator; it fails on the first assertion.
- [ ] **Step 3:** Remove the row, the `markVoices` case, the route and the files.
  `xcodegen generate`.
- [ ] **Step 4:** Grep `Raconte RaconteTests RaconteUITests` for `VoiceMarking`, `markVoices`,
  `Mark voices` and the single word `marking`; drive present-tense hits, comments included,
  to zero. `TypeScaleTests`' list of paper files loses `VoiceMarkingView`.
- [ ] **Step 5:** Run the unit suite and the UI classes touched. The unit count drops by
  exactly the deleted tests; state both numbers.
- [ ] **Step 6:** Commit: `feat: voices are marked in the editor; the Mark voices screen is gone`.

### Task 6: docs

**Files:**
- Modify: `docs/overview.md` (where structure is stored and read), `CLAUDE.md` State.

- [ ] **Step 1:** In `docs/overview.md`, state the two sources of structure and which wins.
- [ ] **Step 2:** Commit: `docs: where an entry's structure lives`.

## Owner smoke (Mac, after the build is cut)

1. About shows the new build number.
2. Open a spoken entry that shows paragraphs and both voices. Click the pencil. Pass: the
   same paragraphs, with `LN:` / `BN:` where the voice changes.
3. Delete one blank line, move one tag to another paragraph, leave. Pass: the reading view
   shows exactly that.
4. Open an entry with no marks, add a blank line and a `BN:` tag, leave. Pass: two
   paragraphs, the second in the other voice.
5. The entry's info sheet has no Mark voices row.
