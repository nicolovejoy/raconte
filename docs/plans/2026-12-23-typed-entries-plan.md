# Typed entries, part one: start an entry by typing

Step two of the editor structure work (`2026-12-22-editor-structure-plan.md`). Issue #232.
Written 2026-12-23 for an unattended run; the owner has not reviewed it. Every choice he
has not ruled on is listed under "Rulings made without the owner" and repeated in the PR body.

## Goal

An entry that has no audio can be given its words by typing. Today the toolbar's New Entry
button already mints a blank entry and opens its screen, but the editor refuses it ("There's
nothing transcribed in this entry to edit yet"), so the only thing a blank entry can hold
is photos. After this work:

1. The editor opens on an entry that never had audio, empty, and saves what is typed as the
   entry's first revision.
2. The entry screen of an audio-less entry with no words offers a Write button.
3. Lists say what kind of entry a row is when it has no audio, where they now say `0:00`.

## Out of scope

- Importing typed files, recording into an existing entry (#107), filtering by origin.
- A stored origin field. Origin is derived (see rulings).
- Any change to an entry that has audio. An audio entry with no transcript stays read-only:
  its words come from transcription (T8, final pass before editing).

## Rulings made without the owner

- R1. "Never had audio" means the manifest decodes and `final.durationFrames == 0` with
  `final.verifiedAt` set, which is what `BlankEntryMinter` writes. A missing or unreadable
  manifest is not editable.
- R2. A typed entry's first revision is an ordinary `userEdit` revision with no parent,
  flagged `textStructure`. No new `RevisionSource` case: the phone on build 45 and the
  CloudKit schema already understand this shape, so nothing needs a schema deploy.
- R3. Origin is derived, never stored: audio present means spoken; no audio and transcript
  text means typed; no audio, no text and at least one image means photo; otherwise empty.
  A stored origin is needed only when a typed entry can gain audio (step three), and is
  designed there.
- R4. New Entry keeps opening the entry screen, which now shows a Write button. It does not
  jump straight into the editor.
- R5. What `TranscriptMerge.accept` does to a flagged revision stays open. It has no
  production caller, so nothing here depends on it.

## Global Constraints

- Work only in the worktree `/Users/nico/src/raconte/.worktrees/typed-entries`, branch
  `feat/typed-entries`. Never touch anything under `~/Library`.
- After adding any source or test file: `xcodegen generate`.
- Mac unit tests, from the worktree root (the entitlements path must be absolute, and
  DerivedData must sit inside the checkout):
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' -derivedDataPath .superpowers/dd CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" test`
  Add `-only-testing:RaconteTests/<Class>` for one class. Never `CODE_SIGNING_ALLOWED=NO`.
- UI tests, simulator only, one class per invocation, in the foreground:
  `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath .superpowers/dd-ui -only-testing:RaconteUITests/<Class> test`
- Every `xcodebuild` Bash call sets `timeout: 600000` and runs in the foreground. Never
  background a build or a test run. Never create, delete or erase a simulator.
- Test first. Each new test is run and seen to fail for the stated reason before the
  production change, and the report quotes that failure. A test that cannot fail is a defect.
- Unit test fixtures use real ULIDs (`ULID.make()`), never strings like `"C1"`.
- Paper screens take a `TypeRole`, never a bare text style or size literal
  (`TypeScaleTests` enforces it). Colours come from `InkTone`.
- Never hand a pushed screen a closure that captures the screen underneath it.
- A UI test reaches places through `openPlace(app, …)` and reads the entry screen's
  transcript through `entryTranscriptText(app)` (`RaconteUITests/UITestNavigation.swift`).
  A UI test that scrolls to a row scrolls until it finds it.
- Comments and docs: plain and terse. When a comment describes behaviour this plan
  changes, update it. After removing or renaming any identifier, grep
  `Raconte RaconteTests RaconteUITests` for it, by one distinctive word.
- No launch-path changes. Nothing here runs at app launch.
- Commit per task, messages in the repo's style (`feat: …`, `test: …`), ending with
  `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.

## Task 1: The editor opens on an entry that never had audio

**Files**
- Modify: `Raconte/Library/EntryChainSnapshot.swift` (`build`)
- Modify: `Raconte/Library/TranscriptEditorModel.swift` (`open`, doc comment point 1)
- Modify: `Raconte/Capture/Debug/UITestSupport.swift` (comment near line 38 only, if stale)
- Test: `RaconteTests/EntryChainSnapshotTests.swift`, `RaconteTests/TranscriptEditorModelTests.swift`

**Behaviour**
- `EntryChainSnapshot.build` returns `.editable` in place of `.readOnlyNoTranscript` when
  the entry never had audio (R1), on all three paths that return it today: `transcript/`
  absent, the unreachable `rawLoad == nil` branch, and `transcript/` present with no
  current revision. The trashed and unreadable-details overrides still win. Content fields
  stay as they are today (no current revision, empty text).
- Put the rule in one pure, testable place, e.g.
  `static func neverHadAudio(captureDirectory: URL) -> Bool`, which decodes
  `manifest.json` with `CaptureCoding`. Any read or decode failure is `false`.
- `TranscriptEditorModel.open()` on such an entry lands in `.editing` with empty text.
  Today a `nil` from `editorSeedText` marks the session unstructured (`seedReadFailed`).
  When the snapshot has no current revision (`currentRevisionID == nil`) there is no
  structure to lose: the seed is `""` and the session is structured, so the saved revision
  is flagged. Do not call `editorSeedText` in that case, or ignore its `nil`.
- An entry WITH audio and no transcript is unchanged: `.readOnly(.readOnlyNoTranscript)`.

**Tests** (each seen failing first)
- `EntryChainSnapshotTests`: a directory made by `BlankEntryMinter.create` is `.editable`
  with `currentRevisionID == nil`; the same with an empty `transcript/` directory; the same
  with only a `draft.json` in `transcript/`. A manifest with `durationFrames > 0` and no
  transcript is `.readOnlyNoTranscript`. A blank entry that is trashed is
  `.readOnlyTrashed`. The two existing no-manifest tests keep passing unchanged.
- `TranscriptEditorModelTests`: open on a blank entry is `.editing` with `text == ""`.
- One end-to-end test on the real `TranscriptRevisionStore` (follow how the existing
  tests in that file or `TranscriptRevisionStoreTests` build a live store): on a blank
  entry, open, set text to two paragraphs separated by a blank line, `done()`. Then the
  chain holds exactly one revision; its `source` is `.userEdit`, `parentID` is nil,
  `textStructure` is non-nil, and `TranscriptChain.plainText` equals the typed text; no
  `draft.json` remains; a fresh `EntryChainSnapshot.build` is `.editable` with that text;
  `EntryTranscriptLoader.fullText` (what Search indexes) returns the typed words.
- Open on a blank entry, type nothing, `done()`: no revision and no `draft.json`.
- `testOpenWithNothingTranscribedRefusesAndNeverWrites` must still pass. If its fixture has
  no manifest it is untouched; if it does, give it a manifest with audio frames.

Commit: `feat: the editor opens on an entry that never had audio`.

## Task 2: Lists say what an audio-less entry is

**Files**
- Create: `Raconte/Library/EntryOrigin.swift`
- Modify: `Raconte/Library/EntryListItem.swift` (a computed `origin`)
- Modify: `Raconte/Library/UI/LibraryView.swift` (the row's duration slot, near line 714)
- Modify: `Raconte/Library/UI/TrashView.swift` (near line 477), `Raconte/Library/UI/EntryInfoSheet.swift` (near line 35)
- Test: create `RaconteTests/EntryOriginTests.swift`

**Behaviour**
- `enum EntryOrigin: Equatable, Sendable { case spoken, typed, photo, empty }` with a pure
  `static func derive(hasAudio: Bool, hasTranscriptText: Bool, imageCount: Int) -> EntryOrigin`
  following R3, and `var label: String?`: `nil` for spoken, `"Typed"`, `"Photo"`, `"Empty"`.
- `EntryListItem.origin` calls `derive` with `hasAudio`, `hasTranscriptText`, `images.count`.
- Wherever a row or sheet prints the duration, a spoken entry prints it exactly as today
  with the same accessibility identifier. Any other origin prints its label in the same
  place and style in place of `0:00`, with identifier `library.row.origin` in the library
  row and `trash.row.origin` in the trash row. In `EntryInfoSheet`, read how the duration
  line is built and replace the duration with the label for a non-spoken entry; keep
  existing identifiers.
- Before changing the row, grep `RaconteUITests` for `row.duration` and for the comment at
  `LibraryView.swift:499`. If a UI test reads `library.row.duration` on a blank or seeded
  audio-less entry, update that test to the new identifier and run its class.

**Tests** (each seen failing first)
- `derive` over all eight input combinations, asserted against a table written out by hand.
- `label` for each case.
- `EntryListItem.origin` for four items built with the file's existing test fixture style:
  one with audio, one with a snippet and no audio, one with an image and no audio or
  snippet, one with nothing.
- `TypeScaleTests` still passes.

Commit: `feat: an audio-less entry's row says typed, photo or empty`.

## Task 3: A Write button on the entry screen, and a blank entry syncs when made

**Files**
- Modify: `Raconte/Library/UI/EntryDetailView.swift` (`transcriptSection`, `recordInviteSection`, `inviteRecordingVisible`)
- Modify: `Raconte/Library/LibraryScreenModel.swift` (`createBlankEntry`)
- Test: `RaconteTests` (the existing class that tests `inviteRecordingVisible`; the existing
  class that tests `createBlankEntry` or `addImage` sync hooks), `RaconteUITests/TranscriptEditorUITests.swift`

**Behaviour**
- Replace `inviteRecordingVisible(hasAudio:imageCount:)` with a pure
  `static func writeInviteVisible(hasAudio: Bool) -> Bool { !hasAudio }`. In
  `transcriptSection`, when the transcript is `.absent` or `.empty` and the entry has no
  audio, show the invite: the line "No words yet." and a button titled "Write" that sets
  `showingEditor = true` (the same state the toolbar pencil sets). Identifiers:
  `detail.writeInvite.text` on the line and `detail.writeInvite.button` on the button. The
  old sentence about the owner's voice becoming the entry's words goes, and so does the
  identifier `detail.recordInvite.text`; update every test that reads it.
- An entry with audio is unchanged: "This entry was not transcribed." and "No speech was
  transcribed." stay as they are.
- `createBlankEntry` calls `await syncHooks?.noteLocalChange(.entry(captureID: captureID))`
  after a successful mint and before the rescan, the way `addImage` in the same file
  notes its image. Today the entry record waits for the next launch's reconcile.

**Tests** (each seen failing first)
- `writeInviteVisible` for both inputs.
- `createBlankEntry` fires exactly one `.entry` change for the new capture id, using the
  recording sync-hooks fake the `addImage` tests use. A failed mint fires none.
- UI test `testTypingIntoANewEntryMakesItsWords` in `TranscriptEditorUITests`: open the
  library with `openPlace`, tap `library.newEntry`, see `detail.writeInvite.button`, tap
  it, type `First line` into the editor's text view (reuse the helpers the class already
  has for typing and for Done), leave the editor, and assert `entryTranscriptText(app)`
  contains `First line` and `detail.writeInvite.button` no longer exists. Then go back to
  the library and assert a `library.row.origin` element with label `Typed` exists.
  If the class's launch helper seeds an entry that gets in the way, launch without the seed.
- Run every UI class that mentions `recordInvite`, `library.newEntry` or
  `row.duration`, one class per invocation, and `TranscriptEditorUITests` whole.

Commit: `feat: a Write button on an entry with no audio and no words`.
