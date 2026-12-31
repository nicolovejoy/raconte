# CLAUDE.md

Current state, intent and conventions. The system is described in
[docs/overview.md](docs/overview.md). Git and the history DB
(`~/.claude/prompt-history.db`) hold the history; PR bodies hold each change's rulings and
smoke steps.

## State (2026-12-31)

- `main` is at build 54: build 53 plus the marker for a build that is not Production
  (PR #257, merged 2026-12-31), pushed.
- **Build 53 is uploaded to TestFlight for iOS and the Mac** (2026-12-30; both uploads
  reported success). Processing on App Store Connect was not checked. Main's CI on the
  library folder merge failed once on `LibraryTrashLingerUITests`; the class passed
  locally on the same tree and the upload went ahead on that. The re-run's result is
  not recorded here.
- `/Applications/Raconte.app` is the TestFlight Mac build 53 (Production), installed by
  the owner. Not yet launched as of 2026-12-31: no `Raconte` folder exists in the
  container. Its first launch should create one and pull the phone's library.
- `/Applications/Raconte Dev.app` is build 54 (dylib UUID
  `129086B8-1E54-3C2F-8B42-3E70DC77CD04`), locally signed, Development, on
  `Raconte-development` (44 captures). **Local builds install there from now on**; the
  name `Raconte.app` belongs to TestFlight. The older Development library is
  `Raconte-development-backup-2026-12-27` beside it.
- A build that is not Production shows an orange strip on every screen
  (`DEVELOPMENT · test library`, or `LOCAL · test library, no sync`) and stamps its Dock
  icon while it runs (PR #257). Seen only on Home (Mac, and an iPhone simulator with the
  marker forced); pushed screens, capture, sheets, an iPad and the live Dock are
  unchecked. The PR body lists three rulings made without the owner.
- The two Mac apps share one bundle id, so one preferences file: the last-used journal
  is overwritten by whichever ran last. What the Production app does when that names a
  journal it lacks is untested.
- The owner pasted a long Word document into the Development library by mistake
  (capture `01MA8NDNPEQKRXJ4BFYJY4EF3B`, journal "Old Writings", 2026-12-19). He will
  re-paste it into Production himself; nothing moves entries between the libraries.
- Owner, 2026-12-27: Raconte is no longer audio-first. Recording, typing and a photo are
  equal ways to begin an entry. On `main` Home's New entry button still starts a
  recording; PR #252 replaces it with the + menu.
- Owner rulings, 2026-12-24: an entry has audio only if it began as a recording; words and
  photos can be added to any entry later, a recording cannot. Esc always pops one level.
- The navigation rework has four rules, built in the order rule 4, rule 2, rule 1,
  rule 3. Rule 4 (ways back, PR #246), rule 2 (one name, icon and picker for the entry
  actions, PR #250) and rule 1 (the + begins every entry: Write, Photo, Speak, headed by
  the journal, PR #252) are merged. The owner merged rules 2 and 1 on 2026-12-30; each
  PR body lists rulings made without him, known limits and a Mac smoke, none yet run.
  Their worktrees and branches are removed; #251 is still open.
  Rule 3 is not planned; the proposal is untracked at `.superpowers/navigation-proposal-2026-12-24.md`,
  mocks at https://claude.ai/artifact/C8J7ddavwm9fPykcj3fFFf. Owner, 2026-12-26: Restore
  stays on the Trash row only. Write from All Entries now files into the last-used
  journal.
- A library folder per environment (#249, PR #254): `Raconte` for Production,
  `Raconte-development` for Development, `Raconte-local` for a build that cannot sync
  (nocloud, the Mac test host, CI). A `Raconte` folder tagged Development is renamed at
  launch; nothing is deleted. The owner accepted the PR's five rulings and passed its
  five-step Mac smoke on build 52 on 2026-12-30; #249 is closed.
- A Mac build can be smoked without the owner's library: launch the app's binary with
  `RACONTE_UITEST_ID` and act on accessibility identifiers through System Events (no
  clicks, no keystrokes), then delete `uitest-<id>` from the container's `Raconte-local` folder.
  It cannot send Esc, type, or read list row labels. Quit the owner's app first: with both
  running, a System Events script keyed on the test copy's pid read the owner's window
  (2026-12-30; nothing was pressed).
- The unit suite runs on the iPhone simulator too (`-scheme Raconte -destination
  'platform=iOS Simulator,name=iPhone 17'`), which does not quit the owner's running Mac app.
- CI: `LibraryTrashLingerUITests` failed twice on main's rule 1 run (2026-12-30, "no
  lingering row after the swipe") on a slow runner, after passing on the PR's identical
  tree an hour before. A re-run was started; its result is not recorded here. Unknown:
  whether the app was slow or the swipe action's tap never registered.
- CI: the UI job fails intermittently in two minutes with `Unable to find a device
  matching the provided destination` (PR #248's wait is unproven against it), one
  backdate test failed once with a `CancellationError`, and GitHub cancels a macOS job
  unrun when no runner is free. Re-run in each case.
- The backup library's capture `01M217SR8AY5T6VG4WQPGPYXD8` has an `entry.json` holding
  "not json", which greyed out Delete Journal for every journal on the Mac. The owner
  refused a manual restore; do not touch it. Unchecked: whether a fresh library pulls a
  healthy copy. Unasked: whether the app should repair from `.bak` itself.
- The repo is public. No license is granted (README, "Rights").

**Next steps:**

1. **Build 50 smoke** (owner, Mac): About must show build 50 and Development. Whether
   the Development entries arrived from iCloud is not recorded. Then the 12 Mac smoke steps in PR #246's body; if step 3 passes,
   close #244.
2. **Production on the Mac** (owner): launch `/Applications/Raconte.app`; About must
   show build 53 and Production, and the phone's library should arrive. Then look at
   `Raconte Dev.app`: About build 54, the orange strip on an entry, the editor and
   capture, and DEV on its Dock icon. No smoke steps are written for either yet.
3. **Select mode's controls (#256)**: the owner's pick, not started. On a large
   Mac window Select is at the top and `Move` / `Trash` at the bottom, and he could not
   find them. He asked for one coherent place, or both places in a big window: "make it
   clean". Brainstorm, then plan. Entry counts on the sidebar's journals and on Home
   (#255, "maybe both") can ride along or follow.
4. **Finish the navigation smoke on build 52** (owner, Mac, handed over two steps at a time). PR #250's
   steps 1 to 10 passed on 2026-12-30; step 11 is owed. A bulk move's
   picker is already titled `Move N entries` (the PR's question about a count is
   settled: the owner wants it, and it is there). Entry counts on the sidebar's journals
   and on Home are filed as #255, not planned. Then PR #252's 11 steps; close
   #251 if they pass. The New Journal name field has no caret when the alert opens from
   the journal picker (#253, undiagnosed).
5. **Owner smokes owed**, steps in each PR's body: New Entry on the phone (PR #245,
   TestFlight build 48); editor Find and metadata (PR #235), then typed breaks (PR #233),
   then close #230; the Mac file chooser (PR #214), then close #210; the multi-shot
   camera (PR #223), then close #195; both photo columns on an iPad.
6. **Typed entries, the rest (#232):** importing typed files, an origin filter, a stored
   origin. #107 can fold into it: what is left is a title field.
7. **Editor:** old text beside the edit
   (`docs/plans/2026-12-16-side-by-side-editor-plan.md`, part 2; decide after using
   part 1). PR #237's body lists eight things left for the owner; item 2 (what merge
   accept does to a flagged revision) has no production caller. #208 is undiagnosed.
8. **Voice recognition (#38):** a diff of 15 edited entries (1,801 machine words) found
   1.4% changed, nearly all names and labels (LN heard as "ellen"). Lead: a name list fed
   to the recognizer. Unchecked: whether `SpeechTranscriber` accepts contextual strings.
9. **Final transcription pass (T8)** before editing, with #51 and #2.
10. **Design sweep:** #173, #55, #86.
11. **Owner-only, any time:** #187, the sync acceptance gate, never run (move the app
    container aside, relaunch, let sync settle, export, verify, compare counts with the
    phone); and #189 (one capture with live transcription on an OS 27 device; the unit
    suite no longer crashes on macOS 27).

## What Raconte is

Native SwiftUI universal app (iOS 26 + macOS 26): a private, single-user journal. An
entry is words, with optional audio and photos, and can begin as a recording, as typing
or as a photo. A recording is kept untouched and its transcript can be re-derived;
nothing a human wrote is ever overwritten by a machine.

Capture smoke doc: `docs/m1-paranoid-tests.md`.

## Identity

- App name: **Raconte**
- Bundle id: `org.pianohouseproject.raconte` (CloudKit container later:
  `iCloud.org.pianohouseproject.raconte`). `pianohouseproject.org` is the owner's
  public-facing namespace for all his work — publisher, not product. Changed 2026-07-31
  from `org.recountly.raconte`, which was product-under-product; nothing had shipped.
- Repo: github.com/nicolovejoy/raconte
- Single user (the owner). No accounts, no server for the time being.

## Stack

- SwiftUI multiplatform target (NOT Catalyst), Swift 6 strict concurrency.
- Capture: AVAudioSession (iOS) / AVAudioEngine tap, append-only PCM segments on disk.
- Transcription (M2): on-device SpeechAnalyzer/SpeechTranscriber (iOS 26 API).
- Storage (M3): GRDB/SQLite + FTS5. Files in the app container.
- Sync (M4): CKSyncEngine → CloudKit private DB, custom zone.
- Xcode project is GENERATED — `project.yml` (XcodeGen) is the source of truth;
  `*.xcodeproj` is gitignored. After clone or project.yml edit: `xcodegen generate`.

## Commands

- `xcodegen generate` — (re)create Raconte.xcodeproj from project.yml

**Signing changed with M4 (2026-08-17) — the old bare macOS commands no longer work.**
The app now carries `com.apple.developer.icloud-*` entitlements, which are _restricted_:
macOS refuses to ad-hoc-sign a binary that has them (`"Raconte" has entitlements that
require signing with a development certificate`). Two macOS recipes, and it matters which:

Test (macOS) — ad-hoc signs against `Raconte-nocloud.entitlements`, the shipping list
minus the three sync keys. **Keeps the sandbox, which is not optional**: `RaconteTests`
runs with the real app as its test host, so an unsandboxed run makes `AppContainer.root()`
the owner's real `~/Library/Application Support/Raconte` rather than a container — the
launching app would scan and sweep his actual archive. Never `CODE_SIGNING_ALLOWED=NO`
here. (`EntitlementsParityTests` pins the override against the generated file, so adding
a capability to project.yml and forgetting the override fails loudly.) The entitlements
path is ABSOLUTE since GRDB (#194): a command-line build setting also reaches the package's own
targets, and a relative path resolves against the package checkout (`Build input file cannot be
found: …/checkouts/GRDB.swift/Raconte/Raconte-nocloud.entitlements`).

📋 **COPY THE BELOW**:

```
xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" test
```

Owner-smoke app build (macOS) — real automatic signing, so the app actually carries the
iCloud entitlement. **This is the only macOS build that can sync.** An app built with the
nocloud override launches and behaves normally but `SyncCoordinator.live()` returns nil
(it reads the signature's entitlement), so a sync smoke against it silently tests
nothing. Needs the iCloud capability enabled on the App ID. Bump `CFBundleVersion` and
append `docs/builds.md` first — About shows `build N: <date>` (#141).

📋 **COPY THE BELOW**:

```
xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' \
  -derivedDataPath /tmp/raconte-smoke -allowProvisioningUpdates build
```

Hand the result over with `ditto` to **`/Applications/Raconte Dev.app`** (since 2026-12-31;
`/Applications/Raconte.app` is the TestFlight build; never a Desktop copy, never bare `cp -R`), and verify identity with
`dwarfdump --uuid` on `Raconte.debug.dylib` (never pick a build by newest mtime in DerivedData).

**Then delete every other macOS `Raconte.app` on the machine, every time** (owner, 2026-09-25,
after Spotlight handed him build 21 with build 23 sitting in `/Applications`). Every local
test run and compile check leaves a same-named bundle behind, and Spotlight ranks them
alongside the real one; there were seventeen. Confirm the only hits are the two in `/Applications`, then
launch it for him so his first look never goes through Spotlight:

📋 **COPY THE BELOW**:

```
rm -rf ~/Library/Developer/Xcode/DerivedData/Raconte-*/Build/Products/Debug/Raconte.app /tmp/raconte-*/Build/Products/Debug/Raconte.app
mdfind "kMDItemCFBundleIdentifier == 'org.pianohouseproject.raconte'" | grep -v iphone
open "/Applications/Raconte Dev.app"
```

- iOS compile check: `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'generic/platform=iOS' CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build`
- iOS simulator: `-destination 'platform=iOS Simulator,name=iPhone 17'` (check `xcrun simctl list devices` for available names). Simulator builds need **no** entitlements override — they don't validate restricted entitlements against a profile.
- UI tests (simulator only — macOS needs interactive automation permission):
  `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' test`

## Working style

- Plan → implement → review via subagents, one task at a time. Test-first for the pure core (state machine, recovery
  planner, segment math) — hardware behind protocols.
- Docs: plain and terse. No grandiose prose.
- Signing: team `8UK463WB83` (in project.yml) is a **paid** Apple
  Developer Program membership — the same team MusicForge ships under. Nothing is gated on
  enrollment: TestFlight, CloudKit containers, push and Live Activities are all available
  now. (Verified 2026-07-31 from the on-disk profiles: App Store distribution profiles and
  year-long expiries, neither of which a free personal team can produce.)
- **UI tests reach places through `openPlace(app, "sidebar.…")` in
  `RaconteUITests/UITestNavigation.swift`.** Never hard-code a navigation tap in a test
  class — `openPlace` already handles the iPhone-collapsed-vs-Mac/iPad-both-columns
  difference (back-button vs. straight tap) in one place.
- **A UI test reads the entry screen's transcript through `entryTranscriptText(app)`**
  (`UITestNavigation.swift`), never `detail.transcript.text` as a static text. An entry whose
  current revision is flagged `textStructure` (any entry edited since PR #237) renders
  through the paragraph layout, where that identifier is a container. PR #237's tasks each
  ran only the UI classes they touched, and `TranscriptEditorUITests` broke unseen for two
  tasks: a change to what the entry screen renders needs the whole UI suite, one class per
  invocation.
- **Nothing that must happen while a capture is running may hang off a view's
  lifecycle.** `CaptureView` is no longer permanently mounted (nav redesign) — it can
  be navigated away from at any time. Anything that must keep working regardless
  (phase dispatch, the idle-timer hold, receipt reconciliation) lives on
  `CaptureScreenModel` itself, driven by the model's own observation of its state,
  never by `.onAppear`/`.onDisappear`/`.onChange` on a view.
- **Paper screens take a `TypeRole`, never a bare text style or a size literal** (#162, PR #169).
  Apple's macOS scale runs ~30% smaller than iOS (`.caption` 10 vs 12, `.body` 13 vs 17) and
  `.dynamicTypeSize` is inert on macOS 26. `TypeRole` (`Raconte/App/TypeScale.swift`) keeps the
  semantic style on iOS and states a literal macOS point size equal to the iOS RENDERED size;
  sizes with no matching style are named `TypeScale` constants per platform.
  `TypeScaleTests.testPaperScreensCarryNoBareTextStyleOrSizeLiteral` enforces it over the twenty-four
  paper files; the capture surface (`CaptureLabel`, 7:1 floor) and `Capture/Debug` are exempt. Two
  traps: `.system(size:)` is REGULAR weight, so a role whose style carries a weight (`.headline`)
  must state it in the macOS branch; and the scan sees only EXPLICIT fonts — a `Text` with no
  `.font` still renders at Apple's macOS 13 pt, so a title that must grow needs the role stated.
- **Never put an `Image` in a macOS `Menu` label.** On macOS a `Menu`'s label discards
  SwiftUI's sizing of a resizable `Image` and paints it at intrinsic size — a 768×1024
  cover photo laid out at 768×1024 _points_, covering the whole screen and pushing the
  rest of the label off-window (#69). Proven by a six-variant harness: no in-place
  clamp and no `.menuStyle` fixes it — the image has to leave the label entirely. A
  `Button` label is fine; the image only breaks inside a `Menu`.
- **A `JournalSpan`/date-range endpoint is a unit, not an instant.** `PartialDate` is
  `Comparable` by `anchorDate`, which fills absent components with the FIRST — "2001"
  anchors to 1 Jan 2001. A naive `start <= d && d <= end` comparison against raw
  `PartialDate`s therefore excludes most of the range it claims to cover. Expand each
  endpoint to its precision's unit before comparing: `start` to the earliest instant of
  its unit, `end` to an EXCLUSIVE upper bound (the first instant of the unit right after
  `end`'s), and test `date >= lowerBound && date < exclusiveUpperBound`. Subtracting a
  fixed second to fake an inclusive bound under-covers the final second of the unit —
  build the exclusive bound from `calendar.dateInterval(of:for:).end` untouched instead.
- **An offscreen `Form` `Section` FOOTER is absent from the accessibility tree until it is
  scrolled into view** — so a UI test asserting on an explanatory footnote below the fold
  finds nothing and fails for the wrong reason. Reveal it with a directional `swipeUp()`
  before querying (a directional scroll, not a fixed distance, so it survives other device
  sizes). Discovered 2026-08-21 on the journal editor's disabled-delete footnote.
- **A UI test that scrolls to reach a row must scroll UNTIL IT FINDS IT, never a fixed
  number of swipes.** The rule above (directional, not a fixed distance) survives a change
  of device; it does not survive a row being ADDED above the assertion, which silently
  pushes the target back below the fold. That is exactly how #118 §7 broke
  `AboutUITests` — one row into About's App section moved three assertions out of reach of
  its single `swipeUp()`. The durable form is `AboutUITests.revealRow(_:_:)`: swipe, check,
  repeat to a bound, since swipes past the end of a list are no-ops. Call such helpers in
  top-to-bottom document order — the scroll only goes down, so a row checked after a lower
  one may already have left the tree off the top.
- **A straggler grep scoped to the target you changed misses the rest of the repo.** #118's
  Task 5 grepped `RaconteUITests` for deleted identifiers and found zero; `Place.swift`,
  `LibraryView.swift` and `HomeView.swift` still named them in comments, and one comment
  cited a test the same PR deleted. Grep `Raconte RaconteTests RaconteUITests` — all three —
  for every deleted symbol, identifier and test name, and drive present-tense hits to zero.
- **`git checkout <branch>` fails when that branch is checked out in a worktree, and a
  chained `&&` command carries on with whatever was already checked out.** The owner's
  measurement build silently ran on `main`. Build from the worktree directory instead, or
  verify the built dylib carries a string only the branch has (`strings … | grep`).
- **`Logger(...).info` lines are not persisted to disk by default** — `log show` returns
  nothing even with `--info` once the process has moved on. Use `.notice` for anything the
  owner will read back after the fact.
- **A phrase grep misses prose that wrapped across a line.** #118 §7 listed three stale
  doc comments; there were FOUR. `JournalHeaderView`'s copy read `permanently-\n  mounted`,
  so every grep for the phrase found three and silently missed `RecordControlsRow`. When
  auditing COMMENTS rather than code, grep a short distinctive fragment that cannot wrap
  (one word, e.g. `permanently`), then count the hits to zero — a phrase match is evidence
  of nothing.
- **A cloud session cannot build or test this project.** Claude Code on the web runs a
  Linux container with NO Swift toolchain — no `xcodebuild`, no `xcodegen`, no `swiftc` —
  so an unattended cloud task cannot run either suite, and CI on the macOS runners is its
  only verification. Write cloud-task prompts that expect this: end at an open PR and let
  CI judge it. What a cloud session CAN still check locally is real: brace/paren balance,
  that a removed accessibility identifier is referenced nowhere, and `git merge-tree` for
  conflicts against a moved main.
- **"Verify the executed test count CHANGED" has an exception: an assertion added to an
  EXISTING test does not move it.** #118 §7 added the `about.buildStamp` assertion inside
  `testAboutScreenShowsVersionEnvironmentAndSyncRows`; UI stayed 61 → 61, correctly. The
  honest verification there is that the count matches the same-day baseline on main (so
  nothing was skipped) and that the run is green with `continueAfterFailure = false` — a
  missing row would have failed the test, not lowered the count.
- **Take the test-count baseline from the latest main CI run, never from a commit
  message or a PR body.** Those numbers go stale the moment anything merges. PR #127
  predicted "2006 against a baseline of 2009" from #116's commit message, which two
  merges (#119, #124) had already overtaken — the real baseline was 2032 and the real
  result 2029. The delta was right and the absolutes were nonsense, which is the
  dangerous shape: it looks like verification. Read `Executed N tests` out of the job
  log of main's most recent CODE-carrying run (docs-only pushes skip CI, so "most
  recent run" is not always the most recent commit). Main after #126+#127: **2029 unit
  (1 skipped), 61 UI**.
- **Two PRs branched from the same base can both be green and still merge into a red
  main.** #126 and #127 both had base `42b514a` and merged 52 seconds apart, so neither
  one's CI ever saw the other's changes; the first run to test the combination was
  main's own, after both were already in. It came out green — the file sets were
  disjoint — but that was luck, not process. When two PRs are open at once: merge one,
  wait for main to go green, then hit **Update branch** on the second before merging it,
  which forces its CI to test the actual combination. Cheap, and it turns "probably
  fine" into evidence.
- **The build stamp lives in About, not on the capture screen** (#118 §7, merged in
  https://github.com/nicolovejoy/raconte/pull/126). Read it at sidebar → About → App →
  `Build`; it is a different fact from the `Version` row beside it, which is the same on
  every install of one build submission. `dwarfdump --uuid` remains the only build identity
  worth quoting when the two disagree.
- **The `RaconteUI` suite exceeds the Bash tool's HARD 10-minute cap** (600000 ms is the
  maximum the tool accepts), so a single whole-suite invocation is killed mid-run and reads
  exactly like a hang. Split it into two or more FOREGROUND `-only-testing:` invocations by
  test class and reconcile the counts against the baseline. Do **not** background it — a
  subagent never receives the completion notification, which is the single most common
  stall on this project (11 instances). The unit suite still fits inside the cap.
- **A `.sheet` attached to a `Form`'s `Section` silently never presents, on iOS 26** —
  observed, mechanism unconfirmed. Attach `.sheet`/`.fullScreenCover` to the screen's
  outer view (the `Form` itself, or above it), never to a `Section` or other child.
- **`.tap()` on a `Toggle` inside a `Form`/`List` hits the row's merged label+switch
  accessibility frame at its CENTRE, which for a full-width row is the label, not the
  switch — the tap silently never flips it.** Real finger taps work fine; this is an
  XCUITest-harness gap. Tap near the trailing edge instead, e.g.
  `coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))` — re-tune the offset
  per row width if a wider layout (iPad) is ever covered.
- **A pushed screen that can be popped without warning must write through on commit,
  never hold a Done-button-shaped batch of unsaved edits.**
  `PlaceRouting.detailPath(afterSelecting:from:path:)` always returns `[]`, so any
  sidebar click (and on the Mac, ⌘1-4) pops the top of `detailPath` with zero chance for
  that screen to intervene. The pattern (`JournalEditorView`, matching `BackdateField`):
  commit each field twice, redundantly — on losing focus (the ordinary case), and again
  in `onDisappear` via an **unstructured `Task {}`, never `.task`** (SwiftUI cancels
  `.task` on disappear, defeating the whole point of the safety net).
- **Never hand a pushed screen a closure that captures the screen underneath it.** On the Mac,
  `navigationDestination(isPresented:)` whose destination took `onMetadataChanged: refreshItem`
  (a method of `EntryDetailView`, so the closure carried the whole view) re-ran both screens
  without end: build 42 hung at 100% CPU on the pencil, and iOS and both test suites were
  green. Pass a `@Binding` or a model instead. Mechanism unconfirmed; the trigger was isolated
  by removing that one argument. No automated test covers it: the Mac has no UI suite. To
  reproduce a Mac-only hang without the owner's library, launch a nocloud build's binary with
  `RACONTE_UITEST_ID` and a seed variable, drive it from a temporary `.task`, and read
  `ps -o %cpu`.

**UI design rules (owner, 2026-08-02):**

- The capture screen pins a near-black background; any system control placed on it must
  pin `.environment(\.colorScheme, .dark)` — ambient-scheme bubbles render dark-on-dark
  in light mode (bit us once).
- Prefer semantic colors over `Color(white:)` literals anywhere the background isn't
  pinned.
- Backdates are sticky: editable with explicit overrides, never clearable by one tap.
  Owner wants metadata edits auditable eventually (fold into T6 revision design).

<!-- SHARED-CONVENTIONS:BEGIN v=db38e6a2b8b3 — auto-managed, do not edit here; source: prompt-lab/workflow/claude-md-shared.md (edit + re-sync) -->
## Shared conventions

<!-- These are Nico's cross-repo output rules. They're materialized into each repo's
CLAUDE.md so every agent (local, cloud, headless) sees them as plain text. Source of
truth: prompt-lab/workflow/claude-md-shared.md — edit there and re-sync, never here. -->

Reasons and incidents: `prompt-lab/docs/shared-conventions-detail.md`.

- **Bare URLs.** Print the full `https://…` or `http://localhost:…` URL. Never a page name alone, never a markdown `[label](url)` link.

- **Number multiple questions** (1., 2., 3.). A single question needs no number. Ask no more than 3 to 5 at a time when they are complicated.

- **Never ask Nico to recall a past event.** Look it up (history DB, git, logs), then propose something concrete. This overrides the brainstorming skill's "walk me through the last time" questions.

- **Recaps carry no issue numbers, PR numbers or commit hashes.** Lead with the change, then what is live, in flight and owed. If he needs one to act, give one full URL. Numbers belong in CLAUDE.md, PR bodies, handoff notes and the session record.

- **Smoke-test instructions stand alone.** Restate the full URL, the steps in order, and what pass and fail look like.

- **Announce a change to someone else only after it is live.** While it is unmerged or undeployed, give the merge and deploy steps and say the message will follow. Hand over the copy-ready text once the deploy is confirmed.

- **Store UTC; bucket and display days in `America/Los_Angeles`.** Implementation: `prompt-lab/web/day_helper.py`.

- **Above a command block, a plain-text label ending in a colon.** Never a bullet, dash, asterisk or number. For anything Nico pastes elsewhere, put a `================` ruler above the label and below the closing fence, outside the fence, each with a blank line before it. Loud copy targets lead the label with `📋` and bold `COPY THE BELOW`.

- **No backslash in a command block.** Write `';'` for `\;`, and one long line in place of a trailing `\`.

- **Reader-facing text lives in content or copy files, not components.** Where a repo ships French (selected-projects, ibuild4you), every string gets its translation and every English edit updates it. Glossary: `prompt-lab/workflow/localization/fr-glossary.md`.

- **A review another agent must act on is a PR comment** (`gh pr comment`). In-session reviews stay in chat. There is no devlog.md; the history DB is the session record.

- **Browser tests run headless, on Edge** (`channel: 'msedge'`). Never `headless: false`, `--headed`, `--debug`, `--ui` or `PWDEBUG` unless Nico asks in this session. For a visual check, take a screenshot or a trace. Only the Claude-in-Chrome extension drives his real Chrome.

- **WebKit on a Mac records no frames.** For local runs set `trace: { mode: 'retain-on-failure', screenshots: false }` (any mode) and leave video off. CI on Linux may keep them. `page.screenshot` is fine. Never `caffeinate -d` for this.
<!-- SHARED-CONVENTIONS:END -->
