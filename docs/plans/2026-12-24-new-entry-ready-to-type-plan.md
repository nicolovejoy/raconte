# New Entry Opens Ready to Type: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** New Entry puts the owner in an editor with the caret placed and a "Start typing" prompt, and an entry he leaves untouched is not kept.

**Architecture:** The entry route gains an `EntryStart` (reading, writing, addingPhoto). `EntryDetailView` opens the editor or the photo picker itself when started that way. One model method, `LibraryScreenModel.discardUntouchedEntry`, re-reads the disk and deletes for good only an entry with no audio, no revision, no draft and no photo. The editor sets its own focus when it reaches the editing state.

**Tech Stack:** SwiftUI (iOS 26 + macOS 26), Swift 6 strict concurrency, XCTest, XCUITest.

**Spec:** this document. The owner's rulings (2026-12-24) are the section below; there is no separate design doc.

## Owner rulings (the spec)

1. New Entry does not stop at the "No words yet." screen. It opens the editor.
2. The caret is in the text when the editor opens, for New Entry and for the pencil, on Mac and phone, with no click.
3. An empty editor shows a grey prompt reading exactly `Start typing`. It goes at the first character.
4. Done or Esc with nothing typed leaves no entry behind, silently (no trash row, no undo row). With words, Done or Esc lands on the entry's reading view.
5. The + becomes a menu with two items, `Write` and `Photo`. Photo makes the entry and opens its screen with the photo picker up; leaving the picker with no photo discards the entry the same way.

## Rulings made without the owner

- Only an entry made by New Entry in this visit can be discarded. An entry opened any other way is never discarded, however empty.
- "Nothing typed" means no revision and no open draft on disk after the editor has finished. Typing and then deleting every character counts as nothing typed.
- The "No words yet." / Write section stays on the entry screen: an existing photo-only or empty entry still needs it.
- The discard is a permanent delete through the existing trash-then-stage path, so its sync delete goes out the same way as any other permanent delete.

## Global Constraints

- Paper screens take a `TypeRole` and `InkTone`, never a bare text style, size literal or `Color(white:)`. `TypeScaleTests` enforces it.
- Never hand a pushed screen a closure that captures the screen underneath it (Mac hang, build 42). Pass a `@Binding`, a value or a model.
- Nothing that must survive a pop may live in `.task`; use an unstructured `Task {}` from `onDisappear`.
- A `.sheet` attaches to the screen's outer view, never to a `Section` or child.
- No `Image` inside a macOS `Menu` label other than an SF Symbol through `Label(_:systemImage:)`.
- UI tests reach places with `openPlace(app, "sidebar.…")` and read the entry screen's text with `entryTranscriptText(app)`; both live in `RaconteUITests/UITestNavigation.swift`.
- A new source or test file needs `xcodegen generate` before it is compiled; check the executed test count went up.
- Work only in `/Users/nico/src/raconte/.claude/worktrees/new-entry`. Never `git checkout` another branch, never `git stash`.
- Every `xcodebuild` call runs in the FOREGROUND with the Bash tool's `timeout: 600000`. Never background it.
- Unit suite (macOS), run from the worktree root, exactly:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' -derivedDataPath "$PWD/.superpowers/dd" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" test`
  Never `CODE_SIGNING_ALLOWED=NO` on macOS: it unsandboxes the test host onto the owner's real library. Add `-only-testing:RaconteTests/<Class>` while iterating.
- UI tests (simulator), one class per invocation:
  `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ui" -only-testing:RaconteUITests/<Class> test`
  Never delete, erase or recreate a simulator. "Executed 0 tests" is an install failure, not a result: stop and report it.
- Never launch a built Mac app, never drive the Mac GUI, never touch `~/Library/Containers/org.pianohouseproject.raconte` or capture `01M217SR8AY5T6VG4WQPGPYXD8`.
- Commit messages: `feat:` / `fix:` / `test:` prefix, plain sentence, ending with the line `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.
- Comments say what the code does and why, plainly. No task numbers, no "per the plan".

## Review Focus

1. The owner types, then clicks another sidebar place before the 2 s save window: the words must be saved and the entry kept (Task 4 test `testDiscardRefusesAnEntryWithAnOpenDraft`, Task 4 wiring order: finish, then discard).
2. A photo lands while the empty editor is open (drop or paste on the Mac): the entry must be kept (Task 3 `testDiscardRefusesAnEntryWithAPhoto`).
3. An old empty entry (synced, or made before this change) is opened with the pencil and left empty: it must still exist (Task 4 UI test `testAnExistingEmptyEntrySurvivesAnEmptyEdit`).
4. Discard is asked twice for one entry (the editor's `onDisappear` and the entry screen's handler race): the second call must report "gone" and delete nothing else (Task 3 `testDiscardIsIdempotent`).
5. The save fails on the way out: nothing is discarded (Task 4 wiring: discard only after `finishIfNeeded()` returned true).

---

### Task 1: The caret is in the text when the editor opens

**Files:**
- Modify: `Raconte/Library/UI/TranscriptEditorView.swift` (the `TextEditor` in `textColumn`, about lines 216-223)
- Test: `RaconteUITests/TranscriptEditorUITests.swift`

**Interfaces:**
- Consumes: `TranscriptEditorModel.state` (`.loading`, `.editing`, `.readOnly`, `.failed`), `@FocusState private var textFocused: Bool`.
- Produces: nothing other tasks call.

Today `.defaultFocus($textFocused, true)` is the only thing asking for focus, and on the Mac it does not take: the owner has to click in the text. The `TextEditor` does not exist while the state is `.loading`, so focus has to be asked for when the state becomes `.editing`.

- [ ] **Step 1: Write the failing UI test** `testTheEditorOpensWithTheCaretInTheText` in `TranscriptEditorUITests`: launch with the seeded entry the class's other tests use, open the entry, press `detail.toolbarEdit`, wait for `editor.text` to hold the seeded text, then call `app.typeText(" caret")` WITHOUT tapping the text view, and wait until the text view's value contains `caret`. Follow the helpers the neighbouring tests use (`launchApp`, `press`, `waitUntil`).
- [ ] **Step 2: Run it** (`-only-testing:RaconteUITests/TranscriptEditorUITests/testTheEditorOpensWithTheCaretInTheText`). It may already pass on the simulator, where `.defaultFocus` can take. Record which in the report. If it passes before the change, say so plainly; the Mac behaviour is the owner's smoke, and this test then stands as a regression pin only.
- [ ] **Step 3: Ask for focus when editing begins.** On the `TextEditor`, add `.onChange(of: model.state, initial: true)` that sets `textFocused = true` when the new state is `.editing`. Keep `.focused($textFocused)`; keep `.defaultFocus`. If setting it synchronously in the change handler does not take on first appearance, set it from a `Task { @MainActor in … }` in the same handler; say in the report which form was needed and how you know.
- [ ] **Step 4: Run** the whole `TranscriptEditorUITests` class. Expected: all pass.
- [ ] **Step 5: Commit** `fix: the editor opens with the caret in the text`.

### Task 2: An empty editor says "Start typing"

**Files:**
- Modify: `Raconte/Library/TranscriptEditorModel.swift` (two statics), `Raconte/Library/UI/TranscriptEditorView.swift` (the `TextEditor`)
- Test: `RaconteTests/TranscriptEditorModelTests.swift` if it exists, else the test file that already tests `TranscriptEditorModel.structureHelp` or `readOnlySentence`; `RaconteUITests/TranscriptEditorUITests.swift`

**Interfaces:**
- Produces: `TranscriptEditorModel.startPrompt: String` (static, value `"Start typing"`), `TranscriptEditorModel.showsStartPrompt(text: String) -> Bool` (static; true only for the empty string, so a lone space or newline hides it), accessibility identifier `editor.startPrompt`.

- [ ] **Step 1: Write the failing unit tests**: `startPrompt == "Start typing"`; `showsStartPrompt(text: "")` is true; false for `" "`, `"\n"` and `"a"`.
- [ ] **Step 2: Run them**; expected: compile failure, the statics do not exist.
- [ ] **Step 3: Add the two statics** beside `structureHelp`.
- [ ] **Step 4: Draw the prompt.** Overlay on the `TextEditor`, aligned top-leading: `Text(TranscriptEditorModel.startPrompt)` in `TypeRole.reading.font` and `InkTone.inkSecondary.color`, `.allowsHitTesting(false)`, identifier `editor.startPrompt`, shown only while `showsStartPrompt(text: model.text)`. Pad it so its first glyph sits where the first typed character will (the text view's own insets differ on iOS and macOS; use an `#if os` pair of named constants in this file, not bare literals in the modifier chain). It must not take focus or clicks.
- [ ] **Step 5: Run the unit tests**; expected: pass.
- [ ] **Step 6: UI test** `testAnEmptyEditorShowsStartTypingUntilTheFirstCharacter`: launch with `seedEntry: false`, `openPlace(app, "sidebar.allEntries")`, press `library.newEntry`, press `detail.writeInvite.button`, assert `editor.startPrompt` exists with label `Start typing`, type `a` into `editor.text`, wait until `editor.startPrompt` does not exist. (Tasks 4 and 5 change how this test reaches the editor; they update it.)
- [ ] **Step 7: Run** the whole `TranscriptEditorUITests` class and `RaconteTests/TypeScaleTests`. Expected: pass.
- [ ] **Step 8: Commit** `feat: an empty editor says Start typing`.

### Task 3: The model can discard an untouched entry

**Files:**
- Modify: `Raconte/Library/LibraryScreenModel.swift` (beside `deleteEntryPermanently`, about line 1224)
- Test: Create `RaconteTests/LibraryScreenModelDiscardTests.swift`, modelled on `RaconteTests/LibraryScreenModelBlankEntryTests.swift` (same fixture construction)

**Interfaces:**
- Consumes: `createBlankEntry(journalID:)`, `chainSnapshot(for:)` (`currentRevisionID`, `openDraft`), `images(for:)`, `item(_:)` (`hasAudio`), `trashEntryCore`, `stagePermanentDelete`, `remover.purge()`, `rescan()`.
- Produces: `@discardableResult func discardUntouchedEntry(_ captureID: String) async -> Bool`.

Contract of `discardUntouchedEntry`: returns `true` when, after the call, the entry does not exist (it was discarded now, or was already gone). Returns `false` and changes nothing when the entry exists and is not untouched. Untouched means ALL of: the library item has no audio; `chainSnapshot` has no current revision and no open draft; `images(for:)` is empty; the entry is not already trashed. Every fact is read fresh inside the call, never passed in. When untouched: stamp trashed, stage the permanent delete, purge, rescan, the same sequence `deleteEntryPermanently` runs after a trash. If the trash stamp lands and the stage fails, restore the entry (`restoreEntryCore`) and return `false`: a failed discard must not leave a row in the Trash.

- [ ] **Step 1: Write the failing tests** (each mints with `createBlankEntry`, real ULIDs, never hand-written ids):
  - `testDiscardRemovesAnUntouchedEntry`: returns true; `item(id)` is nil; the capture directory is gone from the captures root; the entry is not in `trashed`.
  - `testDiscardNotesTheSyncDelete`: with the recording `syncHooks` double the blank-entry tests use, the discard records a local delete for `SyncRecordName.entry(captureID:)`.
  - `testDiscardRefusesAnEntryWithAPhoto`: add an image through `addImage`; returns false; the entry still exists and is not trashed.
  - `testDiscardRefusesAnEntryWithAnOpenDraft`: `writeDraft(captureID:text:now:structured:)` with text `"words"`; returns false; entry exists, not trashed, draft still readable.
  - `testDiscardRefusesAnEntryWithARevision`: write a draft then `closeDraft(… reason: .sessionEnd …)`; returns false; entry exists.
  - `testDiscardRefusesAnEntryWithAudio`: use a fixture capture with audio the way the library tests build one; returns false; entry exists.
  - `testDiscardRefusesATrashedEntry`: trash a blank entry first; returns false; it is still in `trashed`.
  - `testDiscardIsIdempotent`: mint two blank entries; discard the first twice; both calls return true; the second entry still exists.
  - `testDiscardOfAnUnknownIDReturnsTrueAndTouchesNothing`: a freshly made ULID never minted; returns true; item count unchanged.
- [ ] **Step 2: `xcodegen generate`, run the class**; expected: compile failure, no such method.
- [ ] **Step 3: Implement `discardUntouchedEntry`** to the contract above.
- [ ] **Step 4: Prove the guards bite.** For each of the four refusal tests in turn, temporarily remove the one guard it covers, run that test, see it FAIL, put the guard back. Record the four failing outputs in the report. A refusal test that passes with its guard removed is a broken test: fix it.
- [ ] **Step 5: Run the whole unit suite.** Expected: pass, executed count up by 9 on the baseline you measured before Step 1.
- [ ] **Step 6: Commit** `feat: the library can discard an entry nothing was put in`.

### Task 4: New Entry opens in the editor, and an untouched one is not kept

**Files:**
- Create: `Raconte/Library/EntryStart.swift`
- Modify: `Raconte/Library/UI/LibraryView.swift` (`LibraryDestination`, `onCreateEntry`, the + button), `Raconte/App/ContentView.swift` (both `onCreateEntry` closures and the `.entry` destination), `Raconte/Library/UI/EntryDetailView.swift` (init, the editor destination, the `onChange(of: showingEditor)` handler), `Raconte/Library/UI/TranscriptEditorView.swift` (`onDisappear`), every other site that constructs or pattern-matches `LibraryDestination.entry`
- Test: Create `RaconteTests/EntryStartTests.swift`; modify `RaconteUITests/TranscriptEditorUITests.swift`, `RaconteUITests/ImageCaptureUITests.swift`

**Interfaces:**
- Consumes: Task 3's `discardUntouchedEntry(_:) async -> Bool`; Task 2's `editor.startPrompt`.
- Produces:
  - `enum EntryStart: Hashable, Sendable { case reading, writing, addingPhoto }` with `var discardsIfUntouched: Bool` (false for `.reading`, true for the other two).
  - `LibraryDestination.entry(String, highlight: SearchHighlight? = nil, start: EntryStart = .reading)`.
  - `LibraryView.onCreateEntry: (String, EntryStart) -> Void`.
  - `EntryDetailView.init(… highlight:, start: EntryStart = .reading)`.
  - `TranscriptEditorView` gains `let discardsIfUntouched: Bool`.

Behaviour:
- The + button mints with `createBlankEntry` and calls `onCreateEntry(id, .writing)`. `ContentView` appends `.entry(id, start: start)`. Paging (`replaceTopEntry`), Search and every other push keep `.reading`.
- `EntryDetailView` started `.writing` sets `showingEditor = true` once, when it first appears, and never again in that screen's life (a `@State` latch; returning from the editor must not reopen it). If presenting from the initial `@State` value works on both platforms use that; otherwise set it from a once-only `.task`. Say which in the report.
- `.addingPhoto` is accepted by the type and does nothing yet beyond `.reading`; Task 5 gives it behaviour.
- When the editor closes, `EntryDetailView`'s existing `onChange(of: showingEditor)` handler runs its `finishIfNeeded()` as now. Then, only if `start.discardsIfUntouched` AND the finish returned true: `if await model.discardUntouchedEntry(captureID) { dismiss(); return }` before the rescan and refresh. A failed finish never reaches the discard.
- A sidebar click pops both screens at once and that handler may not run. So `TranscriptEditorView.onDisappear`'s unstructured `Task` becomes: `let saved = await model.finishIfNeeded(); if saved && discardsIfUntouched { await library.discardUntouchedEntry(captureID) }`. `EntryDetailView` passes `discardsIfUntouched: start.discardsIfUntouched`. It is a `Bool`, not a closure: the editor must not capture the entry screen.
- `EntryDetailView` itself gets NO `onDisappear` discard: its `onDisappear` also fires when the editor is pushed over it, which would delete the entry under the open editor.

- [ ] **Step 1: Unit tests** in `EntryStartTests`: `discardsIfUntouched` for all three cases; `LibraryDestination.entry("X") == .entry("X", highlight: nil, start: .reading)`; `.entry("X", start: .writing) != .entry("X")`.
- [ ] **Step 2: `xcodegen generate`, run**; expected: compile failure.
- [ ] **Step 3: Add `EntryStart`, widen `LibraryDestination` and `onCreateEntry`, fix every call site.** `grep -rn "\.entry(" Raconte RaconteTests RaconteUITests` and `grep -rn "onCreateEntry" Raconte RaconteTests RaconteUITests` and resolve each hit (`SyncRecordName.entry(captureID:)` is a different type; leave it).
- [ ] **Step 4: Wire the start and the two discard points** as described under Behaviour.
- [ ] **Step 5: Unit suite**; expected: pass, count up by the tests added.
- [ ] **Step 6: UI tests.**
  - Change `TranscriptEditorUITests.testTypingIntoANewEntryMakesItsWords`: after pressing `library.newEntry` the editor is there directly (no `detail.writeInvite.button` press); assert `editor.startPrompt` exists; call `app.typeText("First line")` WITHOUT tapping the text view; Done; the rest unchanged.
  - Change Task 2's `testAnEmptyEditorShowsStartTypingUntilTheFirstCharacter` the same way (no Write press).
  - Add `testLeavingANewEntryEmptyKeepsNothing`: `seedEntry: false`, All Entries, press `library.newEntry`, wait for `editor.text`, press `editor.done`; wait until `library.newEntry` is hittable again (back on the list) and no `library.entryLink` exists; `openPlace(app, "sidebar.trash")` and assert no entry row there either (use the row identifier the existing Trash UI tests query).
  - Add `testAnExistingEmptyEntrySurvivesAnEmptyEdit`: make a new entry and type `x`, Done (it now exists with words); back on the entry screen press `detail.toolbarEdit`, clear the text view to empty, Done; assert the entry screen is still showing (for example `detail.moreButton` exists) and All Entries still lists one `library.entryLink`.
  - `ImageCaptureUITests` has three tests that press `library.newEntry` and expect the entry screen. Leave their intent to Task 5 but keep them green now: after `library.newEntry`, they will be in the editor. For this task, make each type one character and press `editor.done` to reach the entry screen, then carry on; where a test asserted `detail.writeInvite.button`, assert `detail.moreButton` instead. Mark each such bridge with a one-line comment `// Reaches the entry screen through the editor until New Entry offers Photo.`
- [ ] **Step 7: Run the WHOLE UI suite, one class per invocation** (list the classes with `ls RaconteUITests/*UITests.swift`). The entry screen changed, and classes this task did not touch have broken unseen before. Record every class's executed and failed counts in the report.
- [ ] **Step 8: Commit** `feat: New Entry opens in the editor, and an untouched entry is not kept`.

### Task 5: The + offers Write and Photo

**Files:**
- Modify: `Raconte/Library/UI/LibraryView.swift` (the + toolbar item), `Raconte/Library/UI/EntryDetailView.swift` (the `.addingPhoto` start; the iOS picker sheet's dismissal; the Mac direct pick's completion)
- Test: `RaconteUITests/ImageCaptureUITests.swift`, `RaconteUITests/TranscriptEditorUITests.swift`, any other UI class that presses `library.newEntry`

**Interfaces:**
- Consumes: `EntryStart.addingPhoto`, `onCreateEntry(String, EntryStart)`, `discardUntouchedEntry`, `ImagePickRoute.captureImage(isMac:)`, `showingImagePicker`, `showingDirectImagePick`.
- Produces: identifiers `library.newEntry` (the menu), `library.newEntry.write`, `library.newEntry.photo`.

Behaviour:
- The + toolbar item is a `Menu` whose label stays `Label("New Entry", systemImage: "plus")` with identifier `library.newEntry`. Items, in this order: `Label("Write", systemImage: "square.and.pencil")` then `Label("Photo", systemImage: "photo")`. Each mints with `createBlankEntry(journalID: journal?.id)`, and on nil sets `createEntryFailed = true` exactly as today. Write calls `onCreateEntry(id, .writing)`, Photo `onCreateEntry(id, .addingPhoto)`. One private helper mints and routes; the two items do not duplicate it.
- `EntryDetailView` started `.addingPhoto` opens the picker once, on first appearance, by the same route the ⋯ sheet's Add Image row uses (`ImagePickRoute.captureImage(isMac:)`: `.sheet` sets `showingImagePicker`, `.direct` sets `showingDirectImagePick`). Extract that two-line switch into one private method and call it from both places.
- When that first picker closes (the iOS sheet's `onDismiss`, the Mac file chooser's completion, cancelled or not), if `start == .addingPhoto` and this is still the first picker of the visit: `if await model.discardUntouchedEntry(captureID) { dismiss() }`. An entry that received a photo is not untouched, so it stays, and the model's own check is the only test of that. Later pickers in the same visit never discard.
- The multi-shot camera is reached from inside the iOS picker sheet; the check runs when the sheet itself is finally dismissed, not between shots.

- [ ] **Step 1: UI tests first.**
  - Every test that pressed `library.newEntry` to write now presses it and then `library.newEntry.write`. Update `TranscriptEditorUITests` (all sites) and anything else `grep -rn "library.newEntry" RaconteUITests` finds.
  - `ImageCaptureUITests`: remove the three Task 4 bridges. `testNewEntryCreatesABlankEntryAndLandsOnItsDetailScreen` becomes `testNewPhotoEntryOpensThePickerAndCancellingKeepsNothing`: All Entries, `library.newEntry`, `library.newEntry.photo`; the picker sheet appears (assert on the same element the existing picker test asserts on); dismiss it the way that test does; wait until back on the list with no `library.entryLink`.
  - The other two image tests reach an entry screen to open ⋯ and Add Image. They need an entry that survives: create one with Write, type `x`, Done, then continue from the entry screen. Put that in one private helper in the class.
  - Add `testTheNewEntryMenuOffersWriteThenPhoto`: press `library.newEntry`; both items exist; Write's frame is above Photo's.
- [ ] **Step 2: Run** `ImageCaptureUITests` and `TranscriptEditorUITests`; expected: the new and changed tests fail because the menu items do not exist.
- [ ] **Step 3: Build the menu and the `.addingPhoto` start.**
- [ ] **Step 4: Straggler check.** `grep -rn "Reaches the entry screen through the editor" RaconteUITests` returns nothing. `grep -rn "addingPhoto" Raconte` shows the start is consumed in `EntryDetailView`.
- [ ] **Step 5: Run the whole unit suite, then the WHOLE UI suite one class per invocation.** Record every class's counts.
- [ ] **Step 6: Update `docs/overview.md`** where it describes New Entry or the entry screen's Write button: New Entry is a Write / Photo menu, Write opens the editor, an untouched new entry is discarded. Plain and terse, no history.
- [ ] **Step 7: Commit** `feat: New Entry offers Write and Photo`.
