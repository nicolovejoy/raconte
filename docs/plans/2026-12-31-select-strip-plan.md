# Select Mode's Controls in One Strip: Design and Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** In Select mode every control sits at the top of the list, in one strip under the toolbar, the same on iPhone, iPad and the Mac; the count sits under the title.

**Architecture:** One view, `SelectionStrip`, draws the strip for both the entry lists (`LibraryView`) and Trash (`TrashView`). The bottom bar in both screens is deleted. The count is the navigation subtitle, fed by one pure property, `BulkSelection.countLabel`. Nothing about selection, the bulk operations or their dialogs changes.

**Tech Stack:** SwiftUI (iOS 26 + macOS 26), Swift 6 strict concurrency, XCTest, XCUITest.

**Spec:** this document. GitHub issue 256. Mock D1 at https://claude.ai/artifact/3gspyoY8rGC7iq2c5zuMVy.

## Design

### Owner rulings (2026-12-31)

- Every Select mode control is at the top, in a strip under the toolbar, the same on every device.
- `Select All` at the left; `Move` and `Trash` at the right.
- All three are drawn alike: an icon beside the word.
- A small grey `3 selected` sits under the title in the toolbar.
- `Done` stays in the toolbar.
- Entry counts on the sidebar and Home (issue 255) follow later; they are not in this change.

### Rulings made without the owner

- The count under the title is the system navigation subtitle (`.navigationSubtitle`), on every platform. On the Mac that is the window's own subtitle under the title, which is where the Mac puts such a line; no Mac mock was drawn.
- The count shows whenever Select mode is on, `0 selected` included. Outside the mode there is no subtitle.
- Trash's Select mode gets the same strip: `Select All` at the left, `Restore` and `Delete Now` at the right. `Select All` is new in Trash; it selects every deleted entry listed.
- Icons (SF Symbols): Select All `checkmark.circle`; Move `book.closed` and Trash `trash` (from `EntryAction.systemImage`, so the action keeps one icon everywhere); Restore `arrow.uturn.backward`; Delete Now `trash.slash`.
- Trash and Delete Now are red (`role: .destructive`). Move, Trash, Restore and Delete Now are disabled while nothing is selected. Select All is always enabled.
- The strip is the first thing under the toolbar: above the unreadable-journals banner and above a journal's cover band.
- In the entry lists, Select All still skips a row that is lingering after a swipe to Trash.
- Identifiers kept: `library.selectAll`, `library.bulkMove`, `library.bulkTrash`, `trash.bulkRestore`, `trash.bulkDeleteNow`, `library.select`, `library.selectDone`, `trash.select`, `trash.selectDone`. New: `trash.selectAll`. Removed: `library.selectionCount`, `trash.selectionCount` (the subtitle is system chrome and takes no identifier; tests read the text `N selected`).

### Controller rulings (fallbacks an implementer may take; say which in the report)

- If `.navigationSubtitle` does not compile for iOS 26, or the iPhone simulator's accessibility tree does not expose its text as a static text labelled `N selected`, then on iOS only draw the title and count yourself in a `ToolbarItem(placement: .principal)`: a `VStack` of the title (`TypeRole.headline`-like weight, as the system title) and the count (`TypeRole.meta`, `InkTone.inkSecondary`). The Mac keeps `.navigationSubtitle`. The static text must still read exactly `N selected`.

## Global Constraints

- Paper screens take a `TypeRole` and `InkTone`, never a bare text style, size literal or `Color(white:)`. A named `TypeScale` constant through `.system(size:)` is allowed (the old bar did it). `TypeScaleTests` enforces it. A new paper view file is added to `paperScreenFiles` in `RaconteTests/SourceScanning.swift`.
- Never put an `Image` in a macOS `Menu` label. The strip uses `Button`s with `Label`, no `Menu`.
- A `.sheet`, `.alert` or `.confirmationDialog` attaches to the screen's outer view, never to a `Section`, a row or another child. No dialog moves in this change.
- An accessibility identifier goes on the `Button`, never on a container around other identified views. The strip's container takes no identifier.
- UI tests reach places with `openPlace(app, "sidebar.…")` (`RaconteUITests/UITestNavigation.swift`). A test that scrolls to a row scrolls until it finds it.
- A new source or test file needs `xcodegen generate` before it is compiled; check the executed test count went up.
- Work only in `/Users/nico/src/raconte/.claude/worktrees/select-strip` (branch `feat/select-strip`). Never `git checkout` another branch, never `git stash`, never edit `CLAUDE.md`.
- Every `xcodebuild` call runs in the FOREGROUND with the Bash tool's `timeout: 600000`, output redirected to a log under `.superpowers/` and the result read with `grep -E "Executed [0-9]+ tests|error:|TEST (SUCCEEDED|FAILED)"`. If the tool reports it moved to the background, do not wait for a notification (none reaches a subagent): poll with a bounded `pgrep -f xcodebuild` loop in a new call.
- Unit tests run on the simulator, from the worktree root:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ios" test`
  with `-only-testing:RaconteTests/<Class>` while iterating. NEVER run a test with `-destination 'platform=macOS'`: it quits the owner's running app.
- UI tests (simulator), one class per invocation:
  `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ui" -only-testing:RaconteUITests/<Class> test`
  Never delete, erase or recreate a simulator. "Executed 0 tests" is an install failure, not a result: stop and report it.
- The Mac must still compile. Check with a build only, never a test and never a launch:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' -derivedDataPath "$PWD/.superpowers/dd-mac" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" build`
- Never launch a built Mac app, never drive the Mac GUI, never touch `~/Library/Containers/org.pianohouseproject.raconte`. Two copies of the owner's app are running; leave them.
- After removing an identifier, a control or a label, grep `Raconte RaconteTests RaconteUITests docs/overview.md` for it and for one distinctive word of any comment about it (`selectionCount`, `selectionBar`, `bottom`); drive present-tense stale hits to zero.
- Each new test is shown RED first, against the state the step names, and the failing assertion is quoted in the report. A compile error is not RED. A test that cannot fail is a finding to report, not a pass.
- Commit per green step. Messages: `feat:` / `fix:` / `test:` / `refactor:` / `docs:` prefix, plain sentence, ending with the line `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.
- Comments say what the code does and why, plainly. No task numbers, no "per the plan", no issue numbers in new comments.

## Review Focus

1. A narrow strip (iPhone at 390 pt; an iPad or Mac detail column with the sidebar open): the three buttons stay on one line and no word truncates. Each label is `.lineLimit(1)` and `.fixedSize()` (Task 1 UI test asserts the three frames share one row and do not overlap).
2. Nothing selected: Move and Trash are disabled, Select All is not (Task 1 UI test).
3. Leaving the mode: the subtitle goes with it; no `N selected` text remains after Done (Task 1 UI test).
4. A journal's own list: the strip is above the cover band, not under it (Task 1, by placement as the first child; Task 2's reviewer reads it).
5. A bulk action that partly fails keeps the mode on with the failed entries selected, and the subtitle then counts those. `finishBulkAction` is untouched; a reviewer confirms no edit reaches it.

---

### Task 1: The strip, and the entry lists use it

**Files:**
- Create: `Raconte/Library/UI/SelectionStrip.swift`
- Modify: `Raconte/Library/BulkSelection.swift`, `Raconte/Library/UI/LibraryView.swift`, `RaconteTests/SourceScanning.swift` (`paperScreenFiles`)
- Test: `RaconteTests/BulkSelectionTests.swift`, `RaconteUITests/BulkSelectUITests.swift`, `RaconteUITests/UITestNavigation.swift`

**Interfaces:**
- Produces:

```swift
// BulkSelection.swift
extension BulkSelection { var countLabel: String }   // "3 selected", "0 selected", "1 selected"

// SelectionStrip.swift
struct SelectionStripAction: Identifiable {
    let id: String            // the button's accessibility identifier
    let title: String
    let systemImage: String
    var isDestructive = false
    var isDisabled = false
    let perform: () -> Void
}
struct SelectionStrip: View {
    let selectAllIdentifier: String
    let onSelectAll: () -> Void
    let actions: [SelectionStripAction]   // drawn at the right, in order
}

// UITestNavigation.swift
/// The static text "N selected" that Select mode shows under the title.
func selectionCountText(_ app: XCUIApplication, _ count: Int) -> XCUIElement
```

- [ ] **Step 1: Unit test for the count's words.** In `BulkSelectionTests`, `testCountLabelNamesTheCount`: a fresh selection reads `"0 selected"`; after `toggle("a")`, `toggle("b")` it reads `"2 selected"`; after `toggle("a")` again, `"1 selected"`.
- [ ] **Step 2: RED.** Add `countLabel` returning `"selected"` (no number), run `-only-testing:RaconteTests/BulkSelectionTests`, quote the failure. Then implement it properly and run green. Commit.
- [ ] **Step 3: UI test, written before the view changes.** In `BulkSelectUITests`, `testSelectControlsSitInOneStripAboveTheList`, on All Entries with the marker seed:
  - tap `library.select`; wait for `library.selectRow` index 2;
  - `library.selectAll`, `library.bulkMove`, `library.bulkTrash` exist; each one's `frame.maxY <= ` the first `library.selectRow`'s `frame.minY`;
  - left to right without overlap: `selectAll.frame.maxX <= bulkMove.frame.minX`, `bulkMove.frame.maxX <= bulkTrash.frame.minX`; the three `frame.midY` values within 2 pt of each other;
  - with nothing selected: `selectionCountText(app, 0)` exists, `bulkMove.isEnabled == false`, `bulkTrash.isEnabled == false`, `selectAll.isEnabled == true`;
  - tap rows 0 and 1: `selectionCountText(app, 2)` appears, and its `frame.maxY <= selectAll.frame.minY` (the count is in the toolbar, above the strip); `bulkMove.isEnabled == true`;
  - tap `library.selectAll`: `selectionCountText(app, 3)` appears and all three rows have value `"selected"`;
  - tap `library.selectDone`: `selectionCountText(app, 3)` is gone and `library.selectAll` is gone.
  Add `selectionCountText` to `UITestNavigation.swift` as `app.staticTexts["\(count) selected"].firstMatch`.
- [ ] **Step 4: RED.** Run `-only-testing:RaconteUITests/BulkSelectUITests/testSelectControlsSitInOneStripAboveTheList` against the unchanged view. Expected failure: the `frame.maxY <= first row minY` assertion (today's bar is at the bottom). Quote it.
- [ ] **Step 5: `SelectionStrip`.** An `HStack`: the Select All button (`Label("Select All", systemImage: "checkmark.circle")`), a `Spacer`, then one button per action. Every button: `Label` with `.labelStyle(.titleAndIcon)`, `.lineLimit(1)`, `.fixedSize()`, `.buttonStyle(.borderless)`, the identifier on the `Button`; a destructive action is `Button(role: .destructive)`. Font `.system(size: TypeScale.selectionBarText)`. Padding 16 horizontal, 8 vertical; on iOS each button is at least 44 pt tall. Background `InkTone.paperInset.color`, with a `Divider` under it. Add the file to `paperScreenFiles`; run `xcodegen generate`.
- [ ] **Step 6: `LibraryView` uses it.** Delete `selectionBar` and the `.safeAreaInset(edge: .bottom)`. In `screenStack`'s `VStack`, the first child is the strip when `selection.isActive`, built with `selectAllIdentifier: "library.selectAll"`, the existing Select All closure unchanged (it skips lingering rows), and two actions: Move (`EntryAction.moveToJournal.shortTitle`, its `systemImage`, id `library.bulkMove`, `requestMove(selection.sortedIDs)`) and Trash (`EntryAction.moveToTrash.shortTitle`, its `systemImage`, id `library.bulkTrash`, destructive, sets `confirmingBulkTrash`); both disabled while `selection.isEmpty`. On `body`, add `.navigationSubtitle(selection.isActive ? selection.countLabel : "")`. Keep `body` type-checking: if the chain slows, put the subtitle in its own helper like the dialog groups.
- [ ] **Step 7: Update the old tests.** In `BulkSelectUITests`, every `library.selectionCount` read becomes `selectionCountText(app, 2).exists`, and every "left select mode" check becomes `!element(app, "library.selectAll").exists`.
- [ ] **Step 8: Green.** Run `BulkSelectionTests`, `TypeScaleTests`, then the whole `BulkSelectUITests` class, then the Mac build check. Commit.
- [ ] **Step 9: Stragglers.** Grep per Global Constraints for `library.selectionCount`, `selectionBar`, and comments that still say the bar is at the bottom ("bottom action bar", "Select bar" is still a fine name only if it reads true; reword to "Select strip" where it names the control). Fix, commit.

### Task 2: Trash uses the strip, and the docs say so

**Files:**
- Modify: `Raconte/Library/UI/TrashView.swift`, `docs/overview.md`
- Test: `RaconteUITests/BulkSelectUITests.swift`

**Interfaces:**
- Consumes: `SelectionStrip`, `SelectionStripAction`, `BulkSelection.countLabel`, `selectionCountText(_:_:)` from Task 1, exactly as declared there.

- [ ] **Step 1: UI test first.** In `BulkSelectUITests`, `testTrashSelectControlsSitInOneStripAndSelectAllTakesEveryRow`: in All Entries select the top two rows and bulk-trash them through `library.confirmBulkTrash` (as the first test does); `openPlace(app, "sidebar.trash")`; wait for `trash.row.remaining` index 1; tap `trash.select`; then
  - `trash.selectAll`, `trash.bulkRestore`, `trash.bulkDeleteNow` exist, each with `frame.maxY <= ` the first `trash.selectRow`'s `frame.minY`, in that left-to-right order without overlap;
  - `selectionCountText(app, 0)` exists; `trash.bulkRestore.isEnabled == false`;
  - tap `trash.selectAll`: `selectionCountText(app, 2)` appears, both `trash.selectRow` values are `"selected"`, `trash.bulkRestore.isEnabled == true`;
  - tap `trash.bulkRestore`: `trash.empty` appears.
- [ ] **Step 2: RED.** Run that one test against the unchanged `TrashView`. Expected failure: `trash.selectAll` does not exist. Quote it.
- [ ] **Step 3: `TrashView`.** Delete `selectionBar` and the `.safeAreaInset(edge: .bottom)`. Wrap `screenBody` in a `VStack(spacing: 0)` whose first child is the strip when `selection.isActive`: `selectAllIdentifier: "trash.selectAll"`, Select All selects `model.trashed.map(\.captureID)`; actions Restore (`arrow.uturn.backward`, id `trash.bulkRestore`, the existing restore closure) and Delete Now (`trash.slash`, id `trash.bulkDeleteNow`, destructive, sets `confirmingBulkDeleteNow`); both disabled while `selection.isEmpty`. Add `.navigationSubtitle(selection.isActive ? selection.countLabel : "")` beside `.navigationTitle("Trash")` (or the fallback Task 1 took; the dispatch says which). The empty-state placeholder must still centre in the space under the strip.
- [ ] **Step 4: Green.** Run the whole `BulkSelectUITests` class, `TrashedEntryUITests`, `TypeScaleTests`, and the Mac build check. Commit.
- [ ] **Step 5: Docs and stragglers.** In `docs/overview.md`, find what describes Select mode or the Select bar (grep `Select`) and make it say: the controls are a strip under the toolbar on every device, with the count under the title; Trash has Select All. If nothing there describes Select mode, add nothing. Grep per Global Constraints for `trash.selectionCount`, `selectionBar`, `bottom bar`; a now-unused `TypeScale` constant is removed together with its `namedSizes` row only if nothing else reads it. Commit.
