# Navigation Rework, Rule 1 (The + Begins Every Entry): Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The + is the one way to begin an entry, on Home, in All Entries and in a journal: Write, Photo and Speak, under a header that names the journal the entry goes into.

**Architecture:** A pure value, `NewEntryTarget`, decides which journal a + files into and what its header says. One view, `NewEntryMenu`, draws the + for every screen. `LibraryView` and `HomeView` both use it; Home's New entry bar and the library's floating red record circle are deleted. No new storage: the last-used journal is the capture journal `CaptureScreenModel` already keeps (`selectedJournalID`, persisted by `CurrentJournal`), which already follows the last journal opened or recorded into.

**Tech Stack:** SwiftUI (iOS 26 + macOS 26), Swift 6 strict concurrency, XCTest, XCUITest.

**Spec:** this document. Rule 1 of four (`docs/plans/2026-12-26-navigation-rework-plan.md`), GitHub issue 251.

## Owner rulings (2026-12-27 and 2026-12-28)

- Recording, typing and a photo are equal ways to begin an entry.
- A + pressed outside a journal files the entry into the last-used journal. No picker first, nothing Unfiled.
- The + menu opens with the text header `New entry in <journal>`.
- Capture stays in the Mac sidebar.
- Home shows nothing where the New entry bar was, just the + in the toolbar.

## Rulings made without the owner

- Menu order and exact words: header, then `Write` (`square.and.pencil`), `Photo` (`photo`), `Speak` (`mic`). The + label stays `New Entry` with `plus`.
- "Last-used journal" is `CaptureScreenModel.selectedJournalID`. It already becomes the journal last opened (`adoptViewedJournal`) or recorded into, so nothing new is stored and Write or Photo do not change it.
- Inside a journal the header names that journal. Outside, the last-used one.
- When no journal can be named (the registry is unreadable, or the stored id is not in the list), the header is `New entry` alone and Write and Photo make an Unfiled entry, as they do today. Speak behaves as today.
- Speak does exactly what the red circle and Home's bar did: go to Capture and start recording (`beginCapture`), into the scoped journal when there is one. While a recording is already running it only shows Capture; the running recording is not touched.
- Identifiers: `library.newEntry`, `library.newEntry.write`, `library.newEntry.photo` stay. New: `library.newEntry.speak`, and on Home `home.newEntry` (now the toolbar +), `home.newEntry.write`, `home.newEntry.photo`, `home.newEntry.speak`. `library.record` is removed.
- Home's empty state reads `Begin your first entry.` (was `Speak your first entry.`).
- Left for later: a Mac menu-bar item or shortcut for New Entry; a + in Search and Trash; what Home becomes (rule 3).

## Global Constraints

- Paper screens take a `TypeRole` and `InkTone`, never a bare text style, size literal or `Color(white:)`. `TypeScaleTests` enforces it. A new paper view file is added to `paperScreenFiles` in `RaconteTests/SourceScanning.swift`.
- Never put an `Image` in a macOS `Menu` label other than an SF Symbol through `Label`. The header is text only.
- A `.sheet`, `.alert` or `.confirmationDialog` attaches to the screen's outer view, never to a `Section`, a row or another child.
- Never hand a pushed screen a closure that captures the screen underneath it.
- An accessibility identifier goes on the `Button` or `Menu`, never on a container around other identified views.
- Nothing that must happen while a capture is running may hang off a view's lifecycle.
- UI tests reach places with `openPlace(app, "sidebar.…")` and read the entry screen's text with `entryTranscriptText(app)` (`RaconteUITests/UITestNavigation.swift`). A test that scrolls to a row scrolls until it finds it.
- A new source or test file needs `xcodegen generate` before it is compiled; check the executed test count went up.
- Work only in `/Users/nico/src/raconte/.claude/worktrees/nav-plus` (branch `feat/nav-plus`). Never `git checkout` another branch, never `git stash`.
- Every `xcodebuild` call runs in the FOREGROUND with the Bash tool's `timeout: 600000`, output redirected to a log under `.superpowers/` and the result read with `grep -E "Executed [0-9]+ tests|error:|TEST (SUCCEEDED|FAILED)"`. If the tool reports it moved to the background, do not wait for a notification: poll with a bounded `pgrep -f xcodebuild` loop in a new call.
- Unit tests run on the simulator, from the worktree root:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ios" test`
  with `-only-testing:RaconteTests/<Class>` while iterating. NEVER run a test with `-destination 'platform=macOS'`: it quits the owner's running app.
- UI tests (simulator), one class per invocation:
  `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ui" -only-testing:RaconteUITests/<Class> test`
  Never delete, erase or recreate a simulator. "Executed 0 tests" is an install failure, not a result: stop and report it.
- Never launch a built Mac app, never drive the Mac GUI, never touch `~/Library/Containers/org.pianohouseproject.raconte`.
- After removing an identifier, a control or a label, grep `Raconte RaconteTests RaconteUITests docs/overview.md` for it and for one distinctive word of any comment about it (`floating`, `library.record`, `newEntryButton`, `audio-first`); drive present-tense stale hits to zero.
- Each new test is shown RED first: run it before the production change, or against the named wrong implementation, and quote the failing assertion in the report. A compile error is not RED. A test that cannot fail is a finding to report, not a pass.
- Commit per green step. Messages: `feat:` / `fix:` / `test:` / `refactor:` prefix, plain sentence, ending with the line `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.
- Comments say what the code does and why, plainly. No task numbers, no "per the plan".

## Review Focus

1. The stored last-used id names a journal that no longer exists: the header must not show a stale name and the entry must not be filed under a missing journal (Task 1 `testAStoredJournalThatIsGoneNamesNothing`).
2. A + in journal B while the last-used journal is A: the entry goes to B and the header says B (Task 1 `testInsideAJournalThatJournalWins`; Task 2 UI test).
3. Speak from the + while a recording is already running: Capture shows, the recording continues, its journal is unchanged (by reading `beginCapture`'s idle guard; no new code path may call `selectJournal` outside it).
4. A journal renamed after launch: the header shows the new name, because the target is computed from `library.journals` in the view body, never cached (Task 2, by reading).
5. Write from Home, then leave without typing: the blank entry is discarded exactly as from a list (`EntryStart.discardsIfUntouched`; Task 3 UI test `testWriteFromHomeLeavesNothingBehindWhenUntouched`).

---

### Task 1: `NewEntryTarget`, which journal a + files into

**Files:**
- Create: `Raconte/Library/NewEntryTarget.swift`
- Test: `RaconteTests/NewEntryTargetTests.swift`

**Interfaces:**
- Produces:

```swift
struct NewEntryTarget: Equatable, Sendable {
    let journalID: String?
    let journalName: String?
    /// "New entry in <name>", or "New entry" when no journal can be named.
    var header: String
    /// `scopeJournal` is the journal whose list is on screen, nil on Home and in All Entries.
    static func resolve(scopeJournal: Journal?, lastUsedJournalID: String?, journals: [Journal]) -> NewEntryTarget
}
```

- [ ] **Step 1: Write the failing tests** in `NewEntryTargetTests`, with journals built the way `RaconteTests` already builds a `Journal` (grep `Journal(` in `RaconteTests`; ids from `ULID.make()`), names `Paris` and `Garden`:
  - `testInsideAJournalThatJournalWins`: scope `Garden`, last-used `Paris`'s id, both in `journals` → id is Garden's, header `New entry in Garden`.
  - `testOutsideAJournalTheLastUsedJournalIsNamed`: scope nil, last-used Garden's id, journals `[Paris, Garden]` → id Garden's, name `Garden`, header `New entry in Garden`. Two journals with the wanted one second, so "first journal" is a wrong rule the fixture rejects.
  - `testAStoredJournalThatIsGoneNamesNothing`: scope nil, last-used a fresh `ULID.make()`, journals `[Paris, Garden]` → id nil, name nil, header `New entry`.
  - `testNoLastUsedJournalNamesNothing`: scope nil, last-used nil, journals `[Paris]` → id nil, header `New entry`.
  - `testAScopeJournalIsUsedEvenWhenTheListHasNotCaughtUp`: scope `Garden`, journals `[]` → id Garden's, header `New entry in Garden`.
- [ ] **Step 2: `xcodegen generate`, then prove RED** with a stub `resolve` that returns `NewEntryTarget(journalID: journals.first?.id, journalName: journals.first?.name)`: run `-only-testing:RaconteTests/NewEntryTargetTests` and quote the failures. At least `testInsideAJournalThatJournalWins`, `testOutsideAJournalTheLastUsedJournalIsNamed` and `testAStoredJournalThatIsGoneNamesNothing` must fail under it.
- [ ] **Step 3: Implement** `resolve` and `header`.
- [ ] **Step 4: Run the class green**, 5 tests executed.
- [ ] **Step 5: Commit.**

### Task 2: `NewEntryMenu`, and the library's + gains the header and Speak

**Files:**
- Create: `Raconte/Library/UI/NewEntryMenu.swift` (add to `paperScreenFiles`)
- Modify: `Raconte/Library/UI/LibraryView.swift` (the toolbar `Menu`, `createEntry`, `floatingRecordButton` and the list's 84 pt bottom inset that cleared it), `Raconte/App/ContentView.swift` (`detailRoot`, cases `.allEntries` and `.journal`)
- Test: `RaconteUITests/NavigationUITests.swift`, `RaconteUITests/UITestNavigation.swift`, `RaconteUITests/TranscriptEditorUITests.swift`, `RaconteUITests/ImageCaptureUITests.swift`

**Interfaces:**
- Consumes: `NewEntryTarget` (Task 1).
- Produces:

```swift
struct NewEntryMenu: View {
    let target: NewEntryTarget
    /// "library" or "home": identifiers are "<prefix>.newEntry", ".write", ".photo", ".speak".
    let idPrefix: String
    let onWrite: () -> Void
    let onPhoto: () -> Void
    let onSpeak: () -> Void
}
```

  A `Menu` whose content is one `Section(target.header)` holding the three `Button`s with `Label`s (words and symbols from "Rulings made without the owner"), and whose label is `Label("New Entry", systemImage: "plus")`.
- `LibraryView` gains `var lastUsedJournalID: String? = nil` and computes `NewEntryTarget.resolve(scopeJournal: journal, lastUsedJournalID: lastUsedJournalID, journals: model.journals)` in its body. `createEntry` files into the target's `journalID`. `onRecord` is renamed `onSpeak`; `ContentView` passes the same two closures it passes today and `lastUsedJournalID: services.capture.selectedJournalID`.
- `UITestNavigation.swift` gains `func chooseFromNewEntry(_ app: XCUIApplication, _ identifier: String, file:line:)`: it taps the + named by the identifier's first two components (`library.newEntry` or `home.newEntry`), waits for the item and presses it. `TranscriptEditorUITests`' private copy is deleted in favour of it; its callers and `ImageCaptureUITests`' keep passing.

- [ ] **Step 1: Write the failing UI tests** in `NavigationUITests`:
  - Rewrite `testFloatingRecordButtonRoutesToCapture` as `testSpeakFromThePlusReachesCapture` and `testLibraryRecordButtonArrivesAlreadyRecording` as `testSpeakFromThePlusArrivesAlreadyRecording`: same assertions, reached through `chooseFromNewEntry(app, "library.newEntry.speak")` from All Entries. Add to the first: `XCTAssertFalse(app.buttons["library.record"].exists)` before opening the menu.
  - `testWriteFromAllEntriesFilesIntoTheLastUsedJournal`: launch, open All Entries, `chooseFromNewEntry(app, "library.newEntry.write")`, type `filed`, leave the editor the way `TranscriptEditorUITests` does, then assert the entry screen's journal control does not read `Unfiled` and does read the default journal's name. Find that control's identifier in `EntryDetailView`; read the default journal's name from the sidebar's first journal row (`firstJournalRow` in `UITestNavigation.swift`) so the test states no hard-coded name.
  - `testThePlusNamesItsJournal`: open All Entries, tap `library.newEntry`, assert a static text `New entry in <default journal name>` exists. If a menu section header does not reach the accessibility tree on the simulator (check with `app.debugDescription`), delete this one test, say so in the report with the dump's relevant lines, and the header stays covered by Task 1's unit tests.
- [ ] **Step 2: Run `NavigationUITests` RED** and quote the failing assertions (the Speak item missing; the entry reading `Unfiled`).
- [ ] **Step 3: Implement** `NewEntryMenu`, the `LibraryView` changes and the `ContentView` wiring. Delete `floatingRecordButton`, its overlay and the 84 pt inset.
- [ ] **Step 4: Run green**, one class per invocation: `NavigationUITests`, `TranscriptEditorUITests`, `ImageCaptureUITests`, then the whole unit suite on the simulator (the source-scanning tests read these files).
- [ ] **Step 5: Straggler grep** (Global Constraints) for `library.record`, `floating`, `onRecord`. Commit.

### Task 3: Home begins entries with the +

**Files:**
- Modify: `Raconte/Home/UI/HomeView.swift`, `Raconte/App/ContentView.swift` (`detailRoot`, case `.home`)
- Test: `RaconteUITests/HomeUITests.swift`; check `RaconteTests/HomeViewSourceTests.swift`, `RaconteUITests/JournalEditorUITests.swift:565` and `RaconteUITests/NavigationUITests.swift:166` still hold (they wait for `home.newEntry`, which now names the toolbar +)

**Interfaces:**
- Consumes: `NewEntryTarget`, `NewEntryMenu`, `chooseFromNewEntry` (Tasks 1 and 2); `LibraryScreenModel.createBlankEntry(journalID:) async -> String?`; `EntryStart.writing` / `.addingPhoto`.
- `HomeView` keeps `onNewEntry` under the name `onSpeak` and gains `let onCreateEntry: (String, EntryStart) -> Void`. It shows `NewEntryMenu(target: …, idPrefix: "home", …)` in a `.toolbar`, with the target resolved from `scopeJournal: nil`, `capture.selectedJournalID` and `library.journals`. Write and Photo call `library.createBlankEntry(journalID: target.journalID)` and hand the id to `onCreateEntry`; a nil result shows the same failure alert the library shows for it (reuse its wording), attached to Home's outer view. `ContentView` passes `onCreateEntry: { services.router.detailPath.append(.entry($0, start: $1)) }`.
- `newEntryButton` is deleted. `emptyInvitation`'s title becomes `Begin your first entry.`

- [ ] **Step 1: Write the failing UI tests** in `HomeUITests`:
  - Rewrite `testNewEntryGoesToCapture` as `testSpeakFromHomeGoesToCapture`, through `chooseFromNewEntry(app, "home.newEntry.speak")`.
  - `testWriteFromHomeFilesIntoTheLastUsedJournal`: from Home, `chooseFromNewEntry(app, "home.newEntry.write")`, type `from home`, leave the editor, assert the entry's journal control reads the default journal's name (same reading as Task 2's test), then open that journal from the sidebar and assert a row for the entry exists.
  - `testWriteFromHomeLeavesNothingBehindWhenUntouched`: note the entry row count in All Entries, go Home, choose Write, go back without typing, return to All Entries and assert the count is unchanged.
- [ ] **Step 2: Run `HomeUITests` RED**; quote the failures (no `home.newEntry.write`).
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run green**, one class per invocation: `HomeUITests`, `JournalEditorUITests`, `NavigationUITests`, then the whole unit suite on the simulator.
- [ ] **Step 5: Straggler grep** for `newEntryButton`, `Speak your first`, `onNewEntry`, and comments that say Home has a New entry bar or that the app is audio-first; fix `docs/overview.md` where it describes Home's bar or the red circle. Commit.

### Task 4: Whole suites and the PR (controller)

- [ ] iOS device compile check and a Mac build (build only, nocloud entitlements).
- [ ] Whole unit suite on the simulator; every UI class, one per invocation; counts reconciled against the base branch.
- [ ] Mac unit suite only in a window the owner grants.
- [ ] PR against `main`, body with rulings, what no test covers and the Mac smoke steps. Not merged.
