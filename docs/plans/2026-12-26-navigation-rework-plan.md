# Navigation Rework, Part One (Ways Back): Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every screen has a way back that works: Esc pops one level, a click on the selected sidebar row returns to its list, every sheet has a Done or Cancel, a trashed entry opens read-only, and deleting a journal lands on Home.

**Architecture:** Esc is a hidden `.cancelAction` button owned by the one screen that is on top, the mechanism the transcript editor already uses; there is still no menu-bar Esc. `AppRouter` gains two small pure methods (`escape()`, `returnToRoot(ifSelected:)`) that carry the rules and are unit-tested. Read-only is derived from `EntryListItem.isTrashed`, not stored.

**Tech Stack:** SwiftUI (iOS 26 + macOS 26), Swift 6 strict concurrency, XCTest, XCUITest.

**Spec:** this document. The rework has four rules, built as four PRs in the order rule 4, rule 2, rule 1, rule 3. This plan tasks rule 4 only. The other three are listed at the end and each gets its own task list when it is next.

## Owner rulings (the spec for rule 4)

1. Esc always pops one level: an entry to its list, a journal to Home, Edit to the reading view (2026-12-24).
2. Every sheet has a Done or a Cancel.
3. A click on the sidebar row that is already selected returns to that place's list (#244; Mac and iPad).
4. A trashed entry opens read-only.
5. Deleting a journal lands on Home.
6. Esc on any other top-level place (Capture, All Entries, Trash, Search, About) with nothing open over it goes Home (2026-12-26).
7. From the build 47 smoke (2026-12-26): a click on All Entries with an entry open does not return to the list; Esc does not pop an entry opened from All Entries. Both are covered by rulings 1 and 3. His third finding (Write from All Entries makes an Unfiled entry) belongs to rule 1 and is not in this PR.

## Rulings made without the owner

- Esc on a journal's list, All Entries or Trash with Select mode on leaves Select mode; a second Esc goes Home. One rule for every list (amended 2026-12-26; Trash first dropped the selection and went Home).
- Esc on Home does nothing. Esc on Capture goes Home even while recording; the recording carries on, as it does for any other move away.
- Esc on Search goes Home with the search field focused too. The query is kept by the search model as it is for any other move away.
- The journal editor and Revision history are levels too: Esc pops each.
- A trashed entry's screen shows the line `In the Trash. Restore it to make changes.` and offers playback, reading, photo viewing and Copy transcript. It has no pencil, no Write button, no Add Image, no journal or backdate change, no Revision history, no Move to Trash, and ignores dropped and pasted images. Restore stays on the Trash row.
- A Trash row opens its entry by a tap on its text. Restore and Delete Now stay as they are. In Select mode a tap still selects.
- The ⋯ sheet gets `Done`; the journal picker sheet gets `Cancel`.

## Global Constraints

- Paper screens take a `TypeRole` and `InkTone`, never a bare text style, size literal or `Color(white:)`. `TypeScaleTests` enforces it.
- No Esc in `RaconteCommands`: a menu shortcut beats the responder chain and would take Esc from the editor. `AppRouterCommandTests` pins this; leave that test passing.
- At most one `.cancelAction` button may be live in the window at a time. A screen under a pushed screen stays alive on the Mac, so each Esc button is rendered only while its screen is on top.
- Never hand a pushed screen a closure that captures the screen underneath it (Mac hang, build 42). A closure over `services` or the router is fine.
- A `.sheet` attaches to the screen's outer view, never to a `Section` or child.
- An accessibility identifier goes on the `Button`, never on a container around other identified views.
- UI tests reach places with `openPlace(app, "sidebar.…")` and read the entry screen's text with `entryTranscriptText(app)` (`RaconteUITests/UITestNavigation.swift`). A test that scrolls to a row scrolls until it finds it.
- A new source or test file needs `xcodegen generate` before it is compiled; check the executed test count went up.
- Work only in `/Users/nico/src/raconte/.claude/worktrees/nav-returns` (branch `feat/nav-returns`). Never `git checkout` another branch, never `git stash`.
- Every `xcodebuild` call runs in the FOREGROUND with the Bash tool's `timeout: 600000`. Never background it.
- Unit suite (macOS), from the worktree root, exactly:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' -derivedDataPath "$PWD/.superpowers/dd" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" test`
  Never `CODE_SIGNING_ALLOWED=NO` on macOS. A local Mac test run quits the owner's running Raconte, so Tasks 1 to 5 NEVER run this command: it runs once, in Task 6, by the controller, with the owner's go.
- Unit tests in Tasks 1 to 5 run on the simulator, which leaves the Mac app alone (amended 2026-12-26). Wherever a task says to run a unit class or the unit suite, use:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ios" test`
  with `-only-testing:RaconteTests/<Class>` while iterating.
- UI tests (simulator), one class per invocation:
  `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ui" -only-testing:RaconteUITests/<Class> test`
  Never delete, erase or recreate a simulator. "Executed 0 tests" is an install failure, not a result: stop and report it.
- Never launch a built Mac app, never drive the Mac GUI, never touch `~/Library/Containers/org.pianohouseproject.raconte` or capture `01M217SR8AY5T6VG4WQPGPYXD8`.
- After deleting or renaming a symbol, identifier or test, grep `Raconte RaconteTests RaconteUITests` for it and for one distinctive word of any comment about it; drive hits to zero.
- Each new test is shown RED first: run it before the production change and quote the failing assertion in the report.
- Commit messages: `feat:` / `fix:` / `test:` prefix, plain sentence, ending with the line `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.
- Comments say what the code does and why, plainly. No task numbers, no "per the plan".

## Review Focus

1. Esc while the transcript editor is open must finish the edit and land on the reading view, never pop the entry too (Task 2: the entry screen's Esc button is absent while `showingEditor` or `showingRevisionHistory`).
2. Esc while a sheet, alert or confirmation is up must close only that (Task 2 manual list; Task 5 gives the two sheets without a button their own).
3. A click on a different sidebar row must still select it, on the Mac as well, after the tap gesture is added (Task 3 UI test on iPad; the Mac is owner-smoked).
4. An entry trashed from the list and still lingering there for its undo window opens read-only; after Undo it opens editable (Task 4 `testReadOnlyFollowsTheTrashedFlag`).
5. A background sync that removes the current journal while an entry is open must still keep the entry open under All Entries (Task 1 leaves `testAVanishedJournalWithAnEntryPushed…` unchanged and passing).

---

### Task 1: The router's two rules, and delete lands on Home

**Files:**
- Modify: `Raconte/App/Place.swift` (`PlaceRouting.resolve`, `AppRouter`)
- Modify: `Raconte/App/ContentView.swift` (comments that say `.capture` fallback, about lines 117-132)
- Test: `RaconteTests/PlaceRoutingTests.swift`
- Test: `RaconteUITests/JournalEditorUITests.swift` (the delete test's landing assertion)

**Interfaces:**
- Produces: `AppRouter.escape()`, `AppRouter.returnToRoot(ifSelected: Place)`; `PlaceRouting.resolve` returns `.home` for a journal that is gone.

- [ ] **Step 1: Write the failing tests** in `PlaceRoutingTests`:

```swift
func testEscapePopsOneLevelWhenSomethingIsPushed() {
    let router = AppRouter(); router.place = .allEntries
    router.detailPath = [.entry("A"), .journalEditor("j1")]
    router.escape()
    XCTAssertEqual(router.detailPath, [.entry("A")]); XCTAssertEqual(router.place, .allEntries)
}
func testEscapeOnAJournalListGoesHome() {
    let router = AppRouter(); router.place = .journal("j1")
    router.escape()
    XCTAssertEqual(router.place, .home); XCTAssertEqual(router.detailPath, [])
}
func testEscapeOnAnyOtherTopLevelPlaceGoesHome() {
    for place in [Place.capture, .allEntries, .trash, .search, .about, .debug] {
        let router = AppRouter(); router.place = place
        router.escape()
        XCTAssertEqual(router.place, .home)
    }
}
func testEscapeOnHomeDoesNothing() {
    let router = AppRouter()
    router.escape()
    XCTAssertEqual(router.place, .home); XCTAssertEqual(router.detailPath, [])
}
func testReturnToRootClearsThePathOnlyForTheSelectedPlace() {
    let router = AppRouter(); router.place = .allEntries; router.detailPath = [.entry("A")]
    router.returnToRoot(ifSelected: .trash)
    XCTAssertEqual(router.detailPath, [.entry("A")]); XCTAssertEqual(router.place, .allEntries)
    router.returnToRoot(ifSelected: .allEntries)
    XCTAssertEqual(router.detailPath, []); XCTAssertEqual(router.place, .allEntries)
}
func testReturnToRootDoesNotFireJournalSelected() {
    let router = AppRouter(); router.place = .journal("j1"); router.detailPath = [.entry("A")]
    var fired = 0; router.onJournalSelected = { _ in fired += 1 }
    router.returnToRoot(ifSelected: .journal("j1"))
    XCTAssertEqual(fired, 0)
}
```

Change the existing expectations of `.capture` for a vanished journal (`resolve` and the three `reroute` tests with an empty or editor-topped path) to `.home`. Leave the entry-pushed reroute test alone.

- [ ] **Step 2: Run `-only-testing:RaconteTests/PlaceRoutingTests`**. Expected: compile failure on `escape` / `returnToRoot`.
- [ ] **Step 3: Implement.** `escape()`: non-empty path pops one; else `.home` returns and every other place calls `select(.home)`. Exhaustive switch, no `default`. `returnToRoot(ifSelected:)`: when the argument equals `place` and the path is non-empty, set `detailPath = []`; nothing else. `resolve`: `.home` in place of `.capture`. Update the doc comments on `resolve`, `reroute` and in `ContentView` that name the Capture fallback.
- [ ] **Step 4: Run the class again.** Expected: PASS.
- [ ] **Step 5: UI test.** In `JournalEditorUITests`, find the test that deletes a journal and assert it lands on Home: `app.staticTexts`/elements the `HomeUITests` class already uses to recognise Home (reuse its identifier, do not invent one). Run the class. Expected: PASS, same executed count as before this task.
- [ ] **Step 6: Commit** `feat: Esc and re-select rules on the router, and a deleted journal lands on Home`.

### Task 2: Esc pops one level

**Files:**
- Create: `Raconte/App/EscapeAction.swift`
- Modify: `Raconte/Library/UI/EntryDetailView.swift`, `Raconte/Library/UI/RevisionHistoryView.swift`, `Raconte/Library/UI/JournalEditorView.swift`, `Raconte/Library/UI/LibraryView.swift`, `Raconte/Library/UI/TrashView.swift`, `Raconte/App/ContentView.swift`
- Test: `RaconteTests/EscapeActionSourceTests.swift` (create)

**Interfaces:**
- Consumes: `AppRouter.escape()` (Task 1).
- Produces: `extension View { func onEscape(enabled: Bool = true, perform: @escaping () -> Void) -> some View }`; `LibraryView` and `TrashView` each gain `var onEscape: (() -> Void)? = nil`.

- [ ] **Step 1: `onEscape`.** A `.background` holding, only while `enabled`, one `Button` with `.keyboardShortcut(.cancelAction)`, `.opacity(0)` and `.accessibilityHidden(true)`. Not `.hidden()` and not `.disabled`: a hidden view loses its shortcut, and a disabled one may still claim the key. Same shape as the editor's own `Finish` button (`TranscriptEditorView.swift`, the `.background` block); leave that one as it is.
- [ ] **Step 2: Wire it.**
  - `EntryDetailView`: `.onEscape(enabled: !showingEditor && !showingRevisionHistory) { dismiss() }`.
  - `RevisionHistoryView`: `.onEscape { dismiss() }` (add `@Environment(\.dismiss)` if absent).
  - `JournalEditorView`: `.onEscape { dismiss() }` on the `Form`. Its `onDisappear` already commits the name and labels.
  - `LibraryView`: `.onEscape(enabled: onEscape != nil) { … }`: Select mode on, reset the selection the way the bar's own Cancel does (`selection = BulkSelection()`); otherwise call `onEscape`.
  - `TrashView`: the same as `LibraryView`: `.onEscape(enabled: onEscape != nil) { … }`, Select mode on resets the selection the way its own Done does (`selection = BulkSelection()`), otherwise calls `onEscape`.
  - `ContentView.detailRoot`, both `LibraryView` cases (journal and All Entries) and the `TrashView` case: `onEscape: services.router.detailPath.isEmpty ? { services.router.escape() } : nil`.
  - `ContentView.detailRoot`, the `.capture`, `.search`, `.about` and `.debug` cases: `.onEscape(enabled: services.router.detailPath.isEmpty) { services.router.escape() }`. Home gets none.
- [ ] **Step 3: Source test** (`EscapeActionSourceTests`): reads the six files with comments stripped (reuse the comment stripper the existing source-scanning tests use; grep `RaconteTests` for it) and asserts: `RaconteCommands.swift` contains no `cancelAction` and no `.escape`; `EntryDetailView.swift` contains `onEscape(enabled: !showingEditor && !showingRevisionHistory)`; `cancelAction` appears outside `EscapeAction.swift` only in files that had it before this task (`TranscriptEditorView`, `ImageFramingView`, `JournalCoverLightbox`, plus any Task 5 adds). Show it RED by wiring `EntryDetailView` without the `enabled:` argument first.
- [ ] **Step 4: `xcodegen generate`, whole unit suite.** Expected: PASS, count up by the new tests.
- [ ] **Step 5: UI classes that open these screens**, one per invocation: `TranscriptEditorUITests`, `EntryDetailSheetUITests`, `EntryPagingUITests`, `JournalEditorUITests`, `BulkSelectUITests`, `NavigationUITests`. Expected: PASS, counts unchanged (an invisible button must not change what a test finds).
- [ ] **Step 6: Report for the owner's smoke**, in the task report, every place on the Mac where Esc now acts and what it does. The Mac has no UI suite and the self-smoke harness cannot send Esc; say so.
- [ ] **Step 7: Commit** `feat: Esc pops one level, and goes Home from a top-level place`.

### Task 3: A click on the selected sidebar row returns to its list

**Files:**
- Modify: `Raconte/App/SidebarView.swift`
- Test: `RaconteUITests/NavigationUITests.swift`

**Interfaces:**
- Consumes: `AppRouter.returnToRoot(ifSelected:)` (Task 1).

The `List` drops a selection write of the value it already holds, so the click never reaches `router.select`. The row has to hear the tap itself.

- [ ] **Step 1: Failing UI test** `testTappingTheSelectedSidebarRowReturnsToItsList`: `try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)`. Seed one entry the way the class's other tests do, `openPlace(app, "sidebar.allEntries")`, open the entry, tap `sidebar.allEntries` again, assert the entry screen is gone (`detail.moreButton` does not exist) and the list is showing. Then tap `sidebar.trash` and assert Trash shows (a different row still selects). Run on an iPad: `-destination 'platform=iOS Simulator,name=iPad Air 11-inch (M4)' -only-testing:RaconteUITests/NavigationUITests/testTappingTheSelectedSidebarRowReturnsToItsList`. Expected: FAIL at "entry screen is gone".
- [ ] **Step 2: Implement.** On each `SidebarRowView` in the `ForEach`: `.frame(maxWidth: .infinity, alignment: .leading)`, `.contentShape(Rectangle())`, then `.simultaneousGesture(TapGesture().onEnded { services.router.returnToRoot(ifSelected: row.place) })`. `simultaneousGesture`, never `onTapGesture`: on the Mac `onTapGesture` on a row takes the click from the list's own selection. Keep `.tag` and `.accessibilityIdentifier` last, where they are.
- [ ] **Step 3: Run the iPad test.** Expected: PASS. Then the whole `NavigationUITests` class on iPhone 17: PASS, one more test executed and it reports skipped.
- [ ] **Step 4: Commit** `fix: a click on the selected sidebar row returns to its list`.

### Task 4: A trashed entry opens read-only

**Files:**
- Modify: `Raconte/Library/UI/TrashView.swift` (`TrashView`, `TrashEntryRow`), `Raconte/App/ContentView.swift` (`.trash` case), `Raconte/Library/UI/EntryDetailView.swift`, `Raconte/Library/UI/EntryInfoSheet.swift`, `Raconte/Library/UI/ImageFullScreenViewer.swift`
- Test: `RaconteTests/EntryInfoSheetTests.swift` (extend if it exists, else create), `RaconteUITests/TrashedEntryUITests.swift` (create)

**Interfaces:**
- Produces: `TrashView(model:onOpenEntry:)` with `onOpenEntry: (String) -> Void = { _ in }`; `TrashEntryRow` gains `var onOpen: (() -> Void)? = nil`; `EntryInfoSheet` gains `var readOnly: Bool = false` and `static func rows(readOnly: Bool, canCopy: Bool) -> [Row]` where `enum Row { case journal, backdate, addImage, editTranscript, copyTranscript, revisionHistory, trash }`; `ImageFullScreenViewer` gains `var readOnly: Bool = false`.

- [ ] **Step 1: Failing unit tests.**

```swift
func testAReadOnlySheetOffersOnlyCopy() {
    XCTAssertEqual(EntryInfoSheet.rows(readOnly: true, canCopy: true), [.copyTranscript])
    XCTAssertEqual(EntryInfoSheet.rows(readOnly: true, canCopy: false), [])
}
func testAnEditableSheetKeepsEveryRowInOrder() {
    XCTAssertEqual(EntryInfoSheet.rows(readOnly: false, canCopy: true),
                   [.journal, .backdate, .addImage, .editTranscript, .copyTranscript, .revisionHistory, .trash])
    XCTAssertEqual(EntryInfoSheet.rows(readOnly: false, canCopy: false),
                   [.journal, .backdate, .addImage, .editTranscript, .revisionHistory, .trash])
}
```

- [ ] **Step 2: Run, expect a compile failure. Implement `rows` and make the sheet's body draw from it** (same rows, same identifiers, same order; the trash row stays at the bottom, absent when not in the list).
- [ ] **Step 3: Failing UI tests** in `TrashedEntryUITests` (seed and trash an entry the way `LibraryTrashLingerUITests` or `TrashRepairUITests` do):
  - `testATrashedEntryOpensReadOnly`: `openPlace(app, "sidebar.trash")`, tap `trash.row.open`, assert `detail.trashedNotice` exists with label `In the Trash. Restore it to make changes.`, `detail.toolbarEdit` does not exist, the entry's words show (`entryTranscriptText(app)`); open `detail.moreButton` and assert `detail.editButton`, `detail.journalPicker`, `detail.backdateButton`, `entryDetail.images.captureButton`, `detail.revisionHistoryButton` and the Move to Trash row's identifier do not exist and `detail.copyTranscriptButton` does.
  - `testBackFromATrashedEntryReturnsToTheTrash`: back, assert `trash.list` exists and the row count (`trash.row.remaining`) is unchanged.
  - `testReadOnlyFollowsTheTrashedFlag`: in a journal list, swipe an entry to the trash, tap the lingering row, assert `detail.trashedNotice` exists; back, Undo, open it again, assert `detail.toolbarEdit` exists and the notice does not.
- [ ] **Step 4: Implement.**
  - `TrashEntryRow`: when `onOpen` is set, the date line, snippet and remaining line sit inside one `Button` (`.buttonStyle(.plain)`, `.contentShape(Rectangle())`, identifier `trash.row.open`); the Restore / Delete Now row stays outside it. The inner identifiers (`trash.row.date`, `trash.row.remaining`, `trash.row.origin`) must still resolve: `.accessibilityElement(children: .contain)` on the button's label if they do not. `TrashView` passes `onOpen` only outside Select mode. `ContentView`: `TrashView(model:onOpenEntry: { services.router.detailPath.append(.entry($0)) })`.
  - `EntryDetailView`: `private var readOnly: Bool { item.isTrashed }`. When true: no pencil toolbar item; the "No words yet" Write button is not drawn; `handleImageProviders` returns false without adding; the `.task` start switch treats any start as `.reading`; `EntryInfoSheet(readOnly: true, …)`; the image viewer gets `readOnly: true`; the notice line above the transcript, `TypeRole.footnote`, `InkTone.inkSecondary`, identifier `detail.trashedNotice`.
  - `ImageFullScreenViewer`: `readOnly` hides Crop, Remove and Replace.
- [ ] **Step 5: `xcodegen generate`; run** `TrashedEntryUITests`, `TrashRepairUITests`, `LibraryTrashLingerUITests`, `BulkSelectUITests`, `EntryDetailSheetUITests`, `ImageCaptureUITests`, each alone, and the unit suite. Expected: PASS; unit and UI counts up by the new tests.
- [ ] **Step 6: Commit** `feat: a trashed entry opens read-only from the Trash`.

### Task 5: Every sheet has a Done or a Cancel

**Files:**
- Modify: `Raconte/Library/UI/EntryInfoSheet.swift`, `Raconte/Library/UI/JournalPickerSheet.swift`, and any sheet the audit finds
- Test: `RaconteUITests/EntryDetailSheetUITests.swift`, and the class that already opens the journal picker

- [ ] **Step 1: Audit.** `grep -rnE "\.sheet\(|fullScreenCover\(" Raconte` and, for each presented view, find its dismiss button. Known to have one: export confirmation, backdate (both), image framing, image viewer, cover picker, cover lightbox, image picker, custom dates, Fix a Name. Known to lack one: `EntryInfoSheet`, `JournalPickerSheet`. The system photo picker and camera are Apple's and are not ours to change. Put the full table in the task report.
- [ ] **Step 2: Failing UI tests.** `testTheMoreSheetClosesWithDone`: open `detail.moreButton`, tap `detail.infoSheet.done`, assert `detail.infoSheet` is gone and the entry screen is still there. `testTheJournalPickerClosesWithCancel`: open the picker from the ⋯ sheet's Journal row, tap `journalPicker.cancel`, assert the picker is gone and the entry's journal is unchanged.
- [ ] **Step 3: Implement.** `EntryInfoSheet`: a `Done` button trailing in the header row (`@Environment(\.dismiss)`), `TypeRole.navigation`, identifier `detail.infoSheet.done`, `.keyboardShortcut(.cancelAction)`. `JournalPickerSheet`: `ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }`, identifier `journalPicker.cancel`. Neither runs the sheet's pending action: `EntryDetailView.pendingInfoAction` stays nil on Done. Same for anything else the audit finds, named `Cancel` where the sheet has a choice to abandon and `Done` where it does not.
- [ ] **Step 4: Run** `EntryDetailSheetUITests`, the picker's class and `CaptureUITests` (the capture screen presents the same picker). Expected: PASS, counts up by two. Update `EscapeActionSourceTests`'s allowed list for the new `cancelAction` in `EntryInfoSheet`.
- [ ] **Step 5: Commit** `feat: the entry's More sheet and the journal picker can be closed with a button`.

### Task 6: Whole suites and the PR

- [ ] **Step 1:** `git fetch origin && git merge origin/main` if main moved. Whole unit suite. Record `Executed N tests`, and main's baseline from the job log of main's latest code-carrying CI run.
- [ ] **Step 2:** Every `RaconteUITests` class, one invocation each, on iPhone 17; then Task 3's test on the iPad. Record each count.
- [ ] **Step 3:** iOS compile check: `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'generic/platform=iOS' CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build`.
- [ ] **Step 4:** Push and open the PR with `gh pr create --body-file`. The body: what changed in plain words, the rulings made without the owner, what no test covers (Esc anywhere; the sidebar click on the Mac), and the owner's Mac smoke steps, each naming the build number and the exact thing to see. Write `refs #244`, never a closing keyword. Do not merge.

---

## The rest of the rework (not tasked here)

- **Rule 2:** one name, icon and picker for Edit, Move to Journal, Move to Trash and New Journal, everywhere they appear.
- **Rule 1:** the + gains Speak; Home's "New entry" bar and the red circle in lists go. Carries the owner's third finding: Write from All Entries must not leave an Unfiled entry with no home.
- **Rule 3:** sidebar order and collapse, Home as recents, ⌘F for Search.

Three assumptions from the mocks are still unruled and are needed before rule 1, not before this PR: a photo-first entry follows the typed rule (words yes, speech no); + inside a journal files there silently, and from Home or All Entries asks, defaulting to the last journal used; Capture leaves the Mac sidebar.
