# Navigation Rework, Part Two (One Name, Icon and Picker): Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Edit, Move to Journal, Move to Trash and New Journal each have one name, one icon and one picker wherever they appear.

**Architecture:** One enum, `EntryAction`, holds each action's title, short title and SF Symbol; every control reads from it and a source-scanning test keeps the literals out of every other file. The library's two `confirmationDialog` journal choosers are replaced by the existing `JournalPickerSheet`. The three hand-copied New Journal alerts become one `newJournalPrompt` view modifier; each caller keeps its own create behaviour.

**Tech Stack:** SwiftUI (iOS 26 + macOS 26), Swift 6 strict concurrency, XCTest, XCUITest.

**Spec:** this document. Rule 2 of four (`docs/plans/2026-12-26-navigation-rework-plan.md`, "The rest of the rework"). The owner's rule is one sentence: one name, icon and picker for Edit, Move to Journal, Move to Trash and New Journal, everywhere they appear. Everything below it is a ruling made without him.

## Rulings made without the owner

The values, exactly:

- **Edit:** title `Edit`, short `Edit`, icon `pencil`. The entry screen's toolbar pencil, the More sheet's row and the editor's navigation title all read `Edit` (today: `Edit Transcript`, `Edit transcript`, `Edit entry`).
- **Move to Journal:** title `Move to Journal…`, short `Move`, icon `book.closed` (the mocks draw a book for a journal; `folder` goes). The More sheet's row reads `Move to Journal…` and keeps the current journal's name as its trailing value.
- **Move to Trash:** title `Move to Trash`, short `Trash`, icon `trash`. Prose says `the Trash`, capital T, in every confirmation and failure alert.
- **New Journal:** title `New Journal…`, short `New Journal`, icon `plus`. The alert's title is the short form.
- The short title is used only where width is tight: a swipe action and the Select bar. Every menu item, sheet row and confirmation button uses the title.
- One picker: `JournalPickerSheet`, title `Choose Journal`, for a row's Move, the Select bar's Move, the entry screen, the editor and Capture. It shows the current journal with its checkmark; choosing the current journal closes the sheet and writes nothing. For a selection whose entries are in more than one journal, no row is checked.
- The library's picker offers `New Journal…` too: it makes the journal, then moves the entry or the selection into it. The list stays where it is.
- Home's recovered-recording banner says `Move to Trash` in place of `Delete`: it trashes, it does not delete.
- Unchanged, and why: `Write` (it starts words in an entry that has none; rule 1 owns the + menu); the journal name buttons on the entry screen, the editor and Capture (they show a value); Trash's `Delete Now`, `Delete Permanently` and `Empty Trash` (permanent deletion is a different action); `Delete Journal`.
- Left for later, not in this PR: an `Unfiled` choice in the picker; a visible Edit control for a journal (today the cover band); row menus on Home and in Search; menu-bar items for entry actions; New Journal and New Entry sharing `plus` (rule 1 reworks the +).

## Global Constraints

- Paper screens take a `TypeRole` and `InkTone`, never a bare text style, size literal or `Color(white:)`. `TypeScaleTests` enforces it. A new paper view file is added to `paperScreenFiles` in `RaconteTests/SourceScanning.swift`.
- Never put an `Image` in a macOS `Menu` label. Picker rows stay `Button`s.
- A `.sheet`, `.alert` or `.confirmationDialog` attaches to the screen's outer view, never to a `Section`, a row or another child.
- A sheet that leads to an alert shows the alert from the sheet's `onDismiss`, never while the sheet is still up (the `pendingNewJournalPrompt` pattern in `EntryMetadataSheets`).
- Never hand a pushed screen a closure that captures the screen underneath it.
- An accessibility identifier goes on the `Button`, never on a container around other identified views. No identifier that exists today is renamed or removed unless a task says so.
- `EscapeActionSourceTests` pins `EntryMetadataPresenter`'s property names (`showingJournalPicker`, `pendingNewJournalPrompt`, `showingNewJournalPrompt`, `createFailed`, `showingTrashConfirmation`): keep them.
- UI tests reach places with `openPlace(app, "sidebar.…")` and read the entry screen's text with `entryTranscriptText(app)` (`RaconteUITests/UITestNavigation.swift`). A test that scrolls to a row scrolls until it finds it. Alert text fields are reached with `textFields.firstMatch`: their identifiers do not bridge.
- A new source or test file needs `xcodegen generate` before it is compiled; check the executed test count went up.
- Work only in `/Users/nico/src/raconte/.claude/worktrees/nav-actions` (branch `feat/nav-actions`). Never `git checkout` another branch, never `git stash`.
- Every `xcodebuild` call runs in the FOREGROUND with the Bash tool's `timeout: 600000`. Never background it.
- Unit tests in Tasks 1 to 6 run on the simulator, from the worktree root:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ios" test`
  with `-only-testing:RaconteTests/<Class>` while iterating. NEVER run a test with `-destination 'platform=macOS'`: it quits the owner's running app. The controller runs the Mac suite once, in Task 7.
- UI tests (simulator), one class per invocation:
  `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ui" -only-testing:RaconteUITests/<Class> test`
  Never delete, erase or recreate a simulator. "Executed 0 tests" is an install failure, not a result: stop and report it.
- Never launch a built Mac app, never drive the Mac GUI, never touch `~/Library/Containers/org.pianohouseproject.raconte`.
- After changing a label, grep `Raconte RaconteTests RaconteUITests` for the old string and for one distinctive word of any comment about it; drive stale hits to zero.
- Each new test is shown RED first: run it before the production change and quote the failing assertion in the report. A test that cannot fail is a finding to report, not a pass.
- Commit per green step. Messages: `feat:` / `fix:` / `test:` / `refactor:` prefix, plain sentence, ending with the line `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.
- Comments say what the code does and why, plainly. No task numbers, no "per the plan".

## Review Focus

1. A Move chosen from a row's swipe while that row is still lingering for its trash undo, or for a row that has since left the list: the sheet must not move a different entry. The request carries capture ids, never a row position (Task 5 `testARequestKeepsItsIDsWhenTheListChanges`).
2. `New Journal…` from the library picker with a name that fails to save: the failure alert shows and nothing moves (Task 5, by reading: the create result is checked before any move).
3. A bulk move where some entries fail: the failed ones stay selected and the counts are reported, as today (Task 5 keeps `finishBulkAction`; `BulkSelectUITests` stays green).
4. Capture's New Journal still makes the new journal the recording's journal; the entry screen's still moves the entry in; the sidebar's still opens the new journal's editor (Task 4: three existing UI tests, unchanged and passing).
5. A trashed entry still shows no Edit, no Move and no Move to Trash (`TrashedEntryUITests`, unchanged and passing).

---

### Task 1: `EntryAction`, the one place the words and icons live

**Files:**
- Create: `Raconte/Library/UI/EntryAction.swift`
- Test: `RaconteTests/EntryActionTests.swift`

**Interfaces:**
- Produces:
  ```swift
  enum EntryAction: CaseIterable, Sendable {
      case edit, moveToJournal, moveToTrash, newJournal
      var title: String        // "Edit", "Move to Journal…", "Move to Trash", "New Journal…"
      var shortTitle: String   // "Edit", "Move", "Trash", "New Journal"
      var systemImage: String  // "pencil", "book.closed", "trash", "plus"
  }
  ```
  The ellipsis is the single character U+2026.

- [ ] **Step 1:** Write `EntryActionTests` with `testTitles`, `testShortTitles`, `testIcons` (each asserts all four exact values above) and `testEveryIconIsARealSymbol` (for each case, `UIImage(systemName:)` on iOS / `NSImage(systemSymbolName:accessibilityDescription:)` on macOS is non-nil).
- [ ] **Step 2:** `xcodegen generate`; run the class; RED is a compile failure (`cannot find 'EntryAction'`). Then, after Step 3, prove the assertions bite: change `book.closed` to `book.closedx`, see `testIcons` and `testEveryIconIsARealSymbol` fail, restore.
- [ ] **Step 3:** Write the enum. No other file changes.
- [ ] **Step 4:** Run the class: 4 tests pass. Commit `feat: one enum names the four entry actions`.

### Task 2: Edit reads Edit

**Files:**
- Modify: `Raconte/Library/UI/EntryDetailView.swift` (toolbar button, id `detail.toolbarEdit`), `Raconte/Library/UI/EntryInfoSheet.swift` (row, id `detail.editButton`), `Raconte/Library/UI/TranscriptEditorView.swift` (navigation title)
- Test: `RaconteUITests/EntryDetailSheetUITests.swift`, `RaconteUITests/TranscriptEditorUITests.swift`

**Interfaces:** Consumes `EntryAction.edit.title` and `.systemImage`.

- [ ] **Step 1:** In `EntryDetailSheetUITests.testToolbarEditReachesTheEditorDirectly` add `XCTAssertEqual(app.buttons["detail.toolbarEdit"].label, "Edit")` before the tap; in `testMoreButtonOpensInfoSheetAndEditRowReachesTheEditor` add the same for `detail.editButton`. In `TranscriptEditorUITests.testBackingOutOfTheEditorKeepsTheEditAndShowsItOnTheDetailScreen` change the navigation bar it waits for from `Edit entry` to `Edit`.
- [ ] **Step 2:** Run both classes; RED: the two label assertions (`"Edit Transcript"`, `"Edit transcript"`) and the navigation bar wait.
- [ ] **Step 3:** Replace the three literals and both `pencil` literals with `EntryAction.edit`. If the More row's label is not exactly `Edit` to XCUITest because the row merges other text, report what it reads and assert on that.
- [ ] **Step 4:** Run both classes green, and `TrashedEntryUITests`. Grep for `Edit Transcript`, `Edit transcript`, `Edit entry`: zero hits outside docs. Commit `feat: the entry's edit control reads Edit everywhere`.

### Task 3: Move to Trash, one wording

**Files:**
- Modify: `Raconte/Library/UI/LibraryView.swift` (swipe, context menu, Select bar, bulk confirmation, failure titles), `Raconte/Library/UI/EntryInfoSheet.swift` (row), `Raconte/Library/UI/EntryDetailView.swift` (confirmation and failure alert), `Raconte/Capture/UI/RecoveryBanner.swift`
- Test: `RaconteTests/EntryActionTests.swift`, `RaconteUITests/EntryDetailSheetUITests.swift`

**Interfaces:**
- Consumes `EntryAction.moveToTrash`.
- Produces on `EntryAction`: `static let trashConfirmationOne = "Move this entry to the Trash?"`, `static func trashConfirmation(count: Int) -> String` (`"Move 1 entry to the Trash?"`, `"Move 3 entries to the Trash?"`), `static let trashFailedOne = "Couldn’t move this entry to the Trash"`, `static let trashFailedSome = "Some entries couldn’t be moved to the Trash"`.
- New identifiers: `library.row.trashMenu` on the context menu item, `recovery.trash` on the banner's button.

- [ ] **Step 1:** Add `EntryActionTests.testTrashProseSaysTheTrashWithACapital` asserting the five strings above exactly (counts 1 and 3). In `EntryDetailSheetUITests.testTrashRowReachesTheConfirmationDialog` assert `app.buttons["detail.trashButton"].label == "Move to Trash"` and that a static text `Move this entry to the Trash?` exists once the dialog is up.
- [ ] **Step 2:** RED: compile failure for the unit test; the UI test fails on the lowercase `trash?`.
- [ ] **Step 3:** Add the statics; route every label, icon, confirmation title and failure title in the four files through `EntryAction`. Swipe and Select bar use `shortTitle`; the context menu, the More row, both confirmation buttons and the banner use `title`. The banner keeps its destructive role and gains the id.
- [ ] **Step 4:** Run `EntryActionTests`, `EntryDetailSheetUITests`, `CaptureUITests`, `LibraryTrashLingerUITests`, `BulkSelectUITests` green. Grep `the trash` (lowercase) across the three targets: zero hits in string literals. Commit `feat: one wording for Move to Trash`.

### Task 4: One New Journal prompt

**Files:**
- Create: `Raconte/Library/UI/NewJournalPrompt.swift`
- Modify: `Raconte/App/ContentView.swift`, `Raconte/Capture/UI/CaptureView.swift`, `Raconte/Library/UI/EntryMetadataSheets.swift`, `Raconte/App/SidebarView.swift`, `Raconte/App/RaconteCommands.swift`, `Raconte/Library/UI/JournalPickerSheet.swift`
- Test: `RaconteTests/JournalHeaderSourceTests.swift`, `RaconteTests/NewJournalPromptSourceTests.swift` (create)

**Interfaces:**
- Produces:
  ```swift
  extension View {
      /// The New Journal alert: a name field, Create (disabled for a blank name) and Cancel.
      /// `onCreate` receives the typed name; the caller creates and reports its own failure.
      func newJournalPrompt(isPresented: Binding<Bool>, name: Binding<String>,
                            idPrefix: String, onCreate: @escaping (String) -> Void) -> some View
  }
  ```
  Alert title `EntryAction.newJournal.shortTitle`; field placeholder `Journal name`, id `"\(idPrefix).newJournalNameField"`; buttons `Create` and `Cancel`. `idPrefix` values stay `root`, `capture`, `detail`, `editor`.

- [ ] **Step 1:** Write `NewJournalPromptSourceTests.testOnlyTheSharedPromptBuildsTheAlert`: with comments stripped (use the helper in `RaconteTests/SourceScanning.swift`), `NewJournalPrompt.swift` contains `"Journal name"`, and no other file under `Raconte/` does. Update `JournalHeaderSourceTests.testCapturePickerStillOffersSelectionAndCreation` to require `.newJournalPrompt(` and `selectJournal` in `CaptureView.swift` in place of the literal `New Journal`.
- [ ] **Step 2:** RED: both fail (`"Journal name"` is in three files; `CaptureView.swift` has no `.newJournalPrompt(`).
- [ ] **Step 3:** Write the modifier. Replace the three alerts with it; each `onCreate` body is the existing `Create` button's body, unchanged in behaviour. The failure alerts stay where they are. Sidebar button: label `EntryAction.newJournal.shortTitle`, icon from the enum. Menu command and the picker's row: `EntryAction.newJournal.title`, the picker's `plus` from the enum.
- [ ] **Step 4:** Run `NewJournalPromptSourceTests`, `JournalHeaderSourceTests`, `EscapeActionSourceTests`, `AppRouterCommandTests`, `EntryMetadataPresenterTests` green; then UI classes `JournalEditorUITests`, `NavigationUITests`, `EntryDetailSheetUITests` green with no test edited. Commit `refactor: one New Journal prompt for the sidebar, Capture and an entry`.

### Task 5: The library moves entries with the journal picker

**Files:**
- Create: `Raconte/Library/UI/LibraryMoveRequest.swift`
- Modify: `Raconte/Library/UI/LibraryView.swift`, `Raconte/Library/UI/EntryInfoSheet.swift` (Journal row label)
- Test: `RaconteTests/LibraryMoveRequestTests.swift` (create), `RaconteUITests/BulkSelectUITests.swift`, `RaconteUITests/EntryDetailSheetUITests.swift`

**Interfaces:**
- Consumes: `JournalPickerSheet` (unchanged initialiser), `newJournalPrompt`, `EntryAction.moveToJournal`, `LibraryScreenModel.moveEntry(_:toJournal:)`, `bulkMove(_:toJournal:)`, `journalStore`, `rescan()`, `dateLine(forJournal:)`, `entryCount(forJournal:)`, `journalCovers`.
- Produces:
  ```swift
  /// What the library's journal picker is moving: ids, never row positions.
  struct LibraryMoveRequest: Equatable, Identifiable {
      let captureIDs: [String]          // sorted
      let currentJournalID: String?     // the one journal every entry is in, else nil
      var id: String { captureIDs.joined(separator: ",") }
      var isBulk: Bool                  // captureIDs.count > 1
      init?(captureIDs: [String], items: [EntryListItem])   // nil when no id is in `items`
  }
  ```
  `init` drops ids not found in `items`. `currentJournalID` is nil when the entries are in different journals or all unfiled.
- New identifier: `library.row.moveMenu` on the context menu item. `library.row.moveSwipe` and `library.bulkMove` stay.

- [ ] **Step 1:** Write `LibraryMoveRequestTests`: `testOneFiledEntryNamesItsJournal`; `testASelectionInOneJournalNamesIt`; `testAMixedSelectionNamesNoJournal`; `testUnfiledEntriesNameNoJournal`; `testARequestKeepsItsIDsWhenTheListChanges` (build from items A, B; the request's `captureIDs` are still `[A, B]` compared against a later list without A, and a request built from ids none of which are in `items` is nil); `testIDsAreSorted`. Build items with the existing `EntryListItem` test factory (grep `RaconteTests` for one; ids must be real ULIDs).
- [ ] **Step 2:** `xcodegen generate`; RED is a compile failure. After Step 3, prove `testAMixedSelectionNamesNoJournal` bites: return the first item's journal, see it fail, restore.
- [ ] **Step 3:** Write `LibraryMoveRequest`.
- [ ] **Step 4:** Add UI tests. `BulkSelectUITests.testBulkMoveOpensTheJournalPickerAndMovesTheSelection`: in a journal's list, select two entries, tap `library.bulkMove`, assert `journalPicker.sheet` exists, tap another journal's `journalPicker.row.<id>` (or the first row whose label is not the current journal), assert the selection count is gone and both rows have left the list. `EntryDetailSheetUITests` (or the class that owns the More sheet): assert `detail.journalPicker`'s label begins `Move to Journal…`. Use the seed `BulkSelectUITests` already launches with; if it has one journal only, create the second through `sidebar.newJournal` in the test.
- [ ] **Step 5:** RED: the bulk test fails at `journalPicker.sheet` (a confirmation dialog appears instead); the label assertion reads `Journal`.
- [ ] **Step 6:** In `LibraryView`: replace `pendingMoveCaptureID` and `choosingBulkMoveDestination` with `@State private var moveRequest: LibraryMoveRequest?`, plus `pendingNewJournalPrompt`, `showingNewJournalPrompt`, `draftJournalName`, `createJournalFailed` and the request the prompt will act on. Delete both move `confirmationDialog`s, `journalChoices(for:)` and `bulkJournalChoices()`. Attach, on the outer view, `.sheet(item: $moveRequest, onDismiss:)` presenting `JournalPickerSheet(currentJournalID: request.currentJournalID, …)`, the `newJournalPrompt` (idPrefix `library`), and a `Couldn’t create the journal` alert with the message `The journal didn’t save. Try again.`
  - `onSelect`: if the id equals `request.currentJournalID`, do nothing. One id: `moveEntry`, `moveFailed = true` on false. More: `bulkMove`, then `finishBulkAction(…, failureTitle: "Some entries couldn’t be moved")`.
  - New Journal: create through `model.journalStore.create(name:)`; a throw other than `JournalError.emptyName` sets `createJournalFailed` and moves nothing; on success `await model.rescan()`, then move as in `onSelect`.
  - Labels: swipe `EntryAction.moveToJournal.shortTitle`, context menu `.title` with the new id, Select bar `.shortTitle`; icons from the enum. `EntryInfoSheet`'s Journal row label becomes `EntryAction.moveToJournal.title`, icon from the enum, trailing value unchanged.
- [ ] **Step 7:** Run `LibraryMoveRequestTests`, `EntryInfoSheetTests`, `TypeScaleTests`, then UI classes `BulkSelectUITests`, `EntryDetailSheetUITests`, `LibraryTrashLingerUITests`, `TrashedEntryUITests` green. Grep for `journalChoices`, `pendingMoveCaptureID`, `choosingBulkMoveDestination`, `"folder"`: zero hits. Commit `feat: the library moves entries with the journal picker`.

### Task 6: The words stay in one place

**Files:**
- Test: `RaconteTests/EntryActionSourceTests.swift` (create)

- [ ] **Step 1:** Write `testNoOtherFileSpellsAnActionOut`: for every `.swift` file under `Raconte/` except `EntryAction.swift`, with comments stripped, none contains any of the literals `"Move to Trash"`, `"Move to Journal…"`, `"Move to journal"`, `"Move…"`, `"New Journal…"`, `"New Journal"`, `"Edit Transcript"`, `"Edit transcript"`, `"Edit entry"`, `systemImage: "folder"`, `confirmationDialog("Move \(` followed by `to journal`. The failure message names the file and the literal. Add `testTheScanSeesALiteral`: the same scan function, given the source text `Button("Move to Trash") {}`, reports a hit, and given `// "Move to Trash"` reports none.
- [ ] **Step 2:** Run it. If Tasks 2 to 5 left nothing behind it is green on first run, so prove it bites: add `Text("Move to Trash")` to `RecoveryBanner.swift`, see the failure name that file, remove it. Fix any real hit it finds by routing it through `EntryAction`.
- [ ] **Step 3:** Commit `test: the four actions are spelled out in one file only`.

### Task 7: Whole suites and the PR (controller)

- [ ] **Step 1:** `git fetch origin && git merge origin/main` if main moved. Whole unit suite on the simulator. Record `Executed N tests` and main's baseline from the job log of main's latest code-carrying CI run.
- [ ] **Step 2:** Mac unit suite, once, only if `pgrep -x Raconte` finds nothing: `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' -derivedDataPath "$PWD/.superpowers/dd" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" test`.
- [ ] **Step 3:** Every `RaconteUITests` class, one invocation each, on iPhone 17. Record each count.
- [ ] **Step 4:** iOS compile check: `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'generic/platform=iOS' CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build`.
- [ ] **Step 5:** Whole-branch review by a fresh reviewer, with the Review Focus list. Then push and open the PR with `gh pr create --body-file`: what changed in plain words, the rulings made without the owner, what no test covers (the row swipe's Move, the context menu, the Mac's ⌘N, the recovery banner), and the owner's Mac smoke steps, each naming the build number and the exact thing to see. No closing keyword. Do not merge.
