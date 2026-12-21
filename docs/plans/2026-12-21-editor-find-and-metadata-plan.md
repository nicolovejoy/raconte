# Editor: find, and date and journal beside the text

Owner ask, 2026-12-21. Issues #230 (find) and #137 (date and journal are edits too).
Branch `feat/editor-find-and-metadata`, stacked on `feat/photo-columns-keep-place` (PR #229).

## What you get

- ⌘F in the transcript editor opens the system find bar over the text. A toolbar button does
  the same for touch.
- The editor shows the entry's journal and date above the text. Tapping either opens the same
  picker the entry screen uses. The change saves at once; the text being edited is untouched.
- The screen is titled "Edit entry".

## Global Constraints

- Paper screens take a `TypeRole`, never a bare text style or size literal
  (`TypeScaleTests.testPaperScreensCarryNoBareTextStyleOrSizeLiteral`). Colours are `InkTone`.
- A `.sheet` or `.alert` is attached to the screen's outer view, never to a `Form` `Section`.
- An accessibility identifier goes on the control itself, never on a container (a container's
  identifier overwrites its children's).
- The editor is a pushed screen that can be popped without warning: every metadata change is
  written when it is made. No batch of unsaved metadata edits.
- Backdates are sticky: changed through the sheet, removed only by its "Remove backdate" button.
- UI tests reach places through `openPlace` and the helpers already in the test class; a test
  that scrolls to a row scrolls until it finds it.
- Never read the pasteboard in a UI test.
- **Local test runs use the iOS simulator only.** The owner's Mac app is running a smoke; a
  macOS test run would close it. Do not run any `platform=macOS` build or test. Commands:
  - Unit, one class:
    `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath .superpowers/dd -only-testing:RaconteTests/<Class> test`
  - UI, one class:
    `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath .superpowers/dd -only-testing:RaconteUITests/<Class> test`
  - Every `xcodebuild` Bash call is foreground with `timeout: 600000`. Never background one.
  - Never delete or recreate a simulator. "Executed 0 tests" is an install failure, not a result.
  - Run `xcodegen generate` after adding any file.
- The full Mac unit suite and the full UI suite are judged by CI on the PR, not locally.
- Every new test is shown RED first: stash or remove the production change, run the test, and
  quote the failing line in the report. A test that passes without the change is not a test.
- Commit messages: `feat:` / `test:` / `refactor:` plus a plain sentence, ending with
  `Co-Authored-By: Claude <noreply@anthropic.com>`. Do not push. Do not touch `project.yml`'s
  `CFBundleVersion` or `docs/builds.md`.

## Task 1: Find in the editor

Files: `Raconte/Library/UI/TranscriptEditorView.swift`,
`RaconteUITests/TranscriptEditorUITests.swift`. `Raconte/App/RaconteCommands.swift` only if needed.

1. Add `@State private var findShown = false` to `TranscriptEditorView`.
2. On the `TextEditor` in `textColumn`, add `.findNavigator(isPresented: $findShown)`. Leave
   replace enabled: a replace is an ordinary edit and must reach `model.textChanged()` through
   the existing `onChange(of: model.text)`.
3. Add a toolbar button, shown only in the `.editing` and `.failed` states:
   label `Label("Find", systemImage: "magnifyingglass")`, action `findShown.toggle()`,
   `.keyboardShortcut("f", modifiers: .command)`, identifier `editor.find`.
4. Mac: `RaconteCommands` has a "Find in Search" ⌘F command, present only while
   `services.router.claimsSearchFind`. Read it and confirm by reading the router that it is not
   claimed while the editor is the top screen. If it can be, say so in the report as a concern;
   do not redesign the router.
5. Update the stale line in the view's doc comment ("No find/replace, …").
6. UI test `testFindButtonOpensTheFindBarOverTheText` in `TranscriptEditorUITests`, using the
   class's existing helpers to open the seeded entry's editor (seeded text is
   `the machine heard these words`): wait for `editor.text`, press `app.buttons["editor.find"]`,
   then assert the find bar's search field exists within 10 s. Discover its real query by
   printing `app.debugDescription` once while writing the test (do not leave the print in);
   assert on the field itself, not on any element that exists before the press. Then type
   `heard` into it and assert the editor text view's value is still
   `the machine heard these words`.
7. RED proof: with the `.findNavigator` line removed, the test fails at the search-field assert.

Done when: the new test and the two existing tests in `TranscriptEditorUITests` pass on the
simulator.

## Task 2: Journal and date in the editor

Files: new `Raconte/Library/UI/EntryMetadataSheets.swift`; modify
`Raconte/Library/UI/EntryDetailView.swift`, `Raconte/Library/UI/TranscriptEditorView.swift`,
`RaconteUITests/TranscriptEditorUITests.swift`; the paper-file list in `TypeScaleTests` if the
new file must join it.

Today `EntryDetailView` owns the journal picker sheet, the "New Journal" alert that follows it,
the backdate sheet (`backdateSheet`, `openBackdateSheet()`), and the `moveFailed` /
`backdateFailed` alerts, with their `@State`. The editor is pushed over that screen, so those
sheets cannot present while the editor is up.

1. Move that presentation into one shared piece in `EntryMetadataSheets.swift`:
   - `@Observable @MainActor final class EntryMetadataPresenter` holding the presentation
     state (journal picker shown, pending/new-journal prompt and draft name, backdate sheet
     shown with its date and precision drafts, move-failed, backdate-failed) and two entry
     points: `openJournalPicker()` and `openBackdate(for item: EntryListItem)` (the body of
     today's `openBackdateSheet()`).
   - `struct EntryMetadataSheets: ViewModifier` taking the presenter, `model:
     LibraryScreenModel`, `captureID: String`, `item: EntryListItem`, `idPrefix: String` and
     `onChanged: () async -> Void`. It attaches the journal sheet, the new-journal alert, the
     backdate sheet and the two failure alerts, with the same behaviour and the same order of
     operations as today (including the sheet-then-alert `onDismiss` dance and
     `rescan()` before the move into a newly created journal). `onChanged` is called where
     `refresh()` is called today.
   - Identifiers are built from `idPrefix`: with `idPrefix: "detail"` every existing
     identifier is byte-for-byte what it is today (`detail.backdatePicker`,
     `detail.clearBackdateButton`, `detail.backdateSave`, `detail.newJournalNameField`, and
     `PrecisionDatePicker`'s `idPrefix`). Whatever identifiers `JournalPickerSheet` sets
     internally stay as they are.
2. `EntryDetailView` uses the modifier with `idPrefix: "detail"` and its own presenter, and
   loses the moved state and code. Its behaviour does not change. A sheet presented by the
   entry screen and one presented by the editor must never both be asked for at once: the
   entry screen and the editor each own a separate presenter.
3. `TranscriptEditorView` gains `let item: EntryListItem` and
   `let onMetadataChanged: () async -> Void` (the entry screen passes its `item` and its
   `refresh`), its own presenter, and the modifier with `idPrefix: "editor"` on its outer view.
4. A strip at the top of `textColumn`, above the notices, and at the top of `readOnlyBody`
   (metadata stays editable when the transcript is not): two buttons side by side,
   - journal: `Label(item.journal?.name ?? "Unfiled", systemImage: "book.closed")`,
     identifier `editor.journal`, opens the journal picker;
   - date: `Label(<date text>, systemImage: "calendar")`, identifier `editor.date`, opens the
     backdate sheet. The date text is the entry's effective date as the entry screen's header
     already formats it; reuse that formatter, do not write a second one.
   Font `TypeRole.label.font`, colour `InkTone.inkSecondary.color`, each button at least 44
   points tall on iOS. The strip does not take focus from the text on appear.
5. Title: `.navigationTitle("Edit entry")`. Update the test that finds the Back button through
   `navigationBars["Edit transcript"]`. The info sheet's "Edit transcript" row keeps its label.
6. A metadata change must not disturb the edit in progress. Read what `EntryDetailView.refresh()`
   does and what `LibraryScreenModel.moveEntry` / `setBackdate` do to an open editor (see the
   comment near `LibraryScreenModel.swift:712`); if `refresh()` would reload or reset the
   editor's text or draft, give the editor a narrower callback that refreshes `item` only.
7. UI tests in `TranscriptEditorUITests`:
   - `testChangingTheDateInTheEditorKeepsTheTypedText`: open the editor, type ` EXTRA` at the
     end, press `editor.date`, change the precision or date through the sheet, press
     `editor.backdateSave`; assert the editor is still on screen, its text ends in ` EXTRA`,
     and `editor.date`'s label changed from the value read before the press. Then Done; the
     entry screen shows the typed text.
   - `testTheEditorShowsTheJournalAndOpensThePicker`: `editor.journal`'s label is `Unfiled`
     (or the seeded entry's journal name; read the seed), pressing it presents the journal
     picker sheet; dismiss it; the editor is still on screen with its text.
8. RED proof for each: the first fails at `editor.date` with the strip removed; state for the
   second what was removed and where it failed.

Done when: all of `TranscriptEditorUITests`, `EntryDetailSheetUITests` and any other UI class
that touches `detail.backdate*` or `detail.journalPicker` (grep `RaconteUITests`) pass on the
simulator, and `RaconteTests/TypeScaleTests` passes.

## After the tasks

Push, open a PR based on `feat/photo-columns-keep-place`, let CI run both suites. Owner smoke on
the Mac: ⌘F, the Edit menu's Find, and the strip on a wide window with photos showing.
