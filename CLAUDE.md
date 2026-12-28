# CLAUDE.md

Session history up to 2026-09-10 is in [docs/devlog.md](docs/devlog.md); later sessions are in
the history DB (`~/.claude/prompt-history.db`). This file carries the current state, project
intent and conventions. The system itself is described in [docs/overview.md](docs/overview.md).

## State (2026-12-26, evening)

- `main` is at build 49 (48 plus the navigation rework's rule 4, PR #246, merged 2026-12-27;
  Mac build 49, locally signed, is in `/Applications`) and carries typed entries, part one (PR #242), the fix that makes
  Unfiled on the entry screen open the journal picker (PR #243) and New Entry opens ready
  to type (PR #245, merged 2026-12-26). The editor hang fix
  (PR #236), the New Journal create fix (PR #238) and the editor structure work (PR #237)
  merged 2026-12-23.
- `/Applications/Raconte.app` is build 49, locally signed, so it talks to CloudKit
  Development. The owner's New Entry smoke passed on build 47 (2026-12-26); his typed entries
  smoke passed on 46 (2026-12-24). TestFlight has build 48 for iOS AND the Mac (uploaded
  2026-12-26, the first Mac upload since August), which talks to Production: installing
  the TestFlight Mac app replaces `/Applications/Raconte.app` and shows the phone's library.
- Typed entries, part one (#232): an entry that never had audio opens in the editor and its
  typed words become its first revision; lists label audio-less entries Typed, Photo or
  Empty. Plan: `docs/plans/2026-12-23-typed-entries-plan.md`. Left of #232: importing typed
  files, an origin filter, and a stored origin.
- New Entry opens ready to type (PR #245). The + is a Write / Photo menu; Write opens the editor with the caret in the
  text and a grey `Start typing`; a new entry left with nothing in it is discarded
  silently. Plan: `docs/plans/2026-12-24-new-entry-ready-to-type-plan.md`. The PR body
  lists nine rulings made without the owner and what is known and accepted. Its phone
  smoke steps can run on TestFlight build 48.
- Owner, from the build 47 smoke (2026-12-26), all three for the navigation rework: a click
  on All Entries with an entry open does not return to the list (#244); Esc does not pop an
  entry opened from All Entries; Write from All Entries makes an Unfiled entry, which has
  no proper home.
- A Mac build can be smoked without the owner's library: launch the app's binary with
  `RACONTE_UITEST_ID` and act on accessibility identifiers through System Events (no
  clicks, no keystrokes), then delete `uitest-<id>` from the container's `Raconte` folder.
  It cannot send Esc, type, or read list row labels.
- Owner rulings, 2026-12-24: an entry has audio only if it began as a recording; words and
  photos can be added to any entry later, a recording cannot. Esc always pops one level
  (entry to its list; journal to Home or the journal list; Edit to the reading view).
- The navigation rework has four rules, built as four PRs in the order rule 4, rule 2,
  rule 1, rule 3. Rule 4 (ways back: Esc pops one level, a click on the selected sidebar
  row returns to its list (#244), every sheet has Done or Cancel, a trashed entry opens
  read-only, a deleted journal lands on Home) is PR #246, merged 2026-12-27 (CI green), from `feat/nav-returns`
  (worktree `.claude/worktrees/nav-returns`). Locally green on 2026-12-26: Mac unit suite
  2676, all 17 UI classes (98 tests). The PR body lists ten rulings made without the owner,
  the known iPad-keyboard gaps and 12 Mac smoke steps. No test presses Esc anywhere, and
  the Mac sidebar click is unproven: both rest on the smoke. Owner, 2026-12-26: Restore
  stays on the Trash row only. Rules 2, 1 and 3 are not yet planned.
- The unit suite runs on the iPhone simulator too (`-scheme Raconte -destination
  'platform=iOS Simulator,name=iPhone 17'`), which does not quit the owner's running Mac app.
- CI on `main`: the UI job fails intermittently in two minutes with `Unable to find a
  device matching the provided destination`. The runner then lists NO concrete simulator
  at all (only the `Any iOS Simulator Device` placeholder), so it is the runner's
  simulator service not ready, not a missing `iPhone 17`. Seen on the build 48 and 49
  pushes; the merge commit between them passed. PR #248 (merged 2026-12-27) waits for
  `simctl` to list the device first; unproven against the intermittent failure. The UI
  job took 70 minutes on both PRs that day.
- Delete Journal is greyed out for every journal on the Mac: capture
  `01M217SR8AY5T6VG4WQPGPYXD8` (2026-09-08) has an `entry.json` holding "not json"; its
  `.bak` is good. The owner refused a manual restore; do not touch it. Unasked: whether the
  app should repair from `.bak` itself.
- Editor structure, step one of three: the editor shows paragraphs and voices as text (blank
  line = paragraph, `LN:` / `BN:` at a paragraph start = voice), a revision saved from it is
  flagged `textStructure` and the reading view takes its structure from the text, never the
  marker logs. The Mark voices screen and `MarkerCorrectionWriter` are gone. Plan:
  `docs/plans/2026-12-22-editor-structure-plan.md`. PR #237's body lists eight things left
  for the owner to rule on.
- PR #237's last CI run never ran the Mac unit job (no runner; cancelled unrun). The suite
  passed locally on the merged tree: 2606 unit tests. CI's UI job passed on the same commit.
- On `main`, owner-smoked on the Mac: Fix a Name (PR #225, replaces the find and replace
  screen), the entry screen's Edit button (PR #226), the photos beside the transcript editor
  (PR #227; plan `docs/plans/2026-12-16-side-by-side-editor-plan.md`, part 1) and the entry
  screen's photos beside the text on wide screens (PR #228).
- On `main` since 2026-12-19: the photo columns keep their place between the entry screen and
  the editor (PR #229). Mac build 41 was cut for its smoke; the result is not recorded here.
- On `main`, not yet smoked: the Mac's direct file chooser (#210, PR #214) and the multi-shot
  camera (#195, PR #223; iOS only, in TestFlight build 40). Deferred follow-ups:
  #220 and #222.
- On `main` since 2026-12-22, not yet smoked: Find, and the journal and date, in the
  transcript editor (PR #235; refs #230 and #137, closes neither; plan
  `docs/plans/2026-12-21-editor-find-and-metadata-plan.md`).
- Also on `main` since 2026-12-22, not yet smoked: a typed line break and a paragraph mark
  make one break in the reading view (PR #233). It merged minutes after #235 from the same
  base, so main's own CI run is the first test of the two together.
- Filed 2026-12-21: #230 (Find in the editor), #231 (basic formatting), #232 (typed entries),
  #234 (a failed New Journal create is silent). Filed 2026-12-23: #241 (cover image removal
  needs undo).
- #219 and #170 are closed. Crop: #201, #203 and #206 are closed.
- CI: `JournalCaptureContextTests.testResumeWithBackdateOffDoesNotEraseAPreviouslyStoredBackdate`
  failed once on CI with a `CancellationError` (PR #227's first run) and passed on the re-run
  and locally. Intermittent, cause unknown. GitHub's macOS runners also cancel a job unrun
  when none is free; re-run it.
- The repo is public. No license is granted (README, "Rights").

**Next steps:**
1. **Phone smoke of New Entry** (owner, TestFlight build 48): the 9 steps in PR #245's
   body. **Mac TestFlight is unblocked** (2026-12-27): the tester
   seat is on the owner's gmail Apple Account, the Mac's App Store was on me.com; the Mac's
   App Store is now on gmail (memory: testflight-internal-tester-email). The Mac's
   Development library was moved to `Raconte-development-backup-2026-12-27` beside the
   `Raconte` folder in the container, so the TestFlight build starts empty. Whether he
   installed build 48 and the phone's library arrived is not recorded.
   **Environment detection fix (PR #247, merged 2026-12-27):** every profile for this
   app, App Store ones included, lists both environments, so the old parser detected
   `production` for every build. Now the Mac reads its signature (a named environment
   wins; a claimed container with none named is Development) and iOS settles the
   profile's array by `get-task-allow`. It merged with its own UI job red on
   `LibraryTrashLingerUITests` (65 to 92 s on the runner, 25 s and green locally, green
   on PR #248 from the same base). `/Applications/Raconte.app` is still the unfixed
   local build 49: do not launch it; cut build 50 from `main` first. Unproven until
   then: About on a locally signed Mac build shows Development. Open, owner has no
   strong preference: whether the next local build makes a fresh Development library
   or the TestFlight Mac build goes in first. The gate wipes bookkeeping only, so one
   `Raconte` folder used by both would push each environment's entries into the other:
   move the folder aside at every switch (#249, filed 2026-12-27: a library folder per
   environment).
2. **Editor Find and metadata smoke** (owner, Mac build 44 carries it): the steps in
   PR #235's body, then the reading view's typed breaks (PR #233's body). After the Find
   smoke passes, close #230 by hand.
3. **Close #234 by hand** (PR #238 fixed it) and decide #59, #60, #208, #231 against PR #237.
4. **Navigation rework, rule 4 (PR #246, merged):** install Mac build 49 (cut from `main`)
   with real signing (it replaces whatever is in `/Applications`; ask first if the
   TestFlight Mac app is installed there), then the 12 Mac smoke steps in the PR body. If
   step 3 passes, close #244 by hand after the merge. Then plan rule 2, rule 1, rule 3
   (proposal text, untracked, at `.superpowers/navigation-proposal-2026-12-24.md`; mocks at
   https://claude.ai/artifact/C8J7ddavwm9fPykcj3fFFf).
   Recording into an existing entry is dropped (owner, 2026-12-24); what merge accept does
   to a flagged revision is still open (PR #237's body, item 2) and has no production caller.
5. **Mac file chooser smoke** (owner, #210, Mac build 41): the 8 steps in PR #214's body.
6. **iPad look at both photo columns** (owner, TestFlight build 40): the editor and the entry
   screen, never yet seen on an iPad. Keeping their place needs a later upload.
7. **Multi-shot camera device look** (owner, #195, TestFlight build 40): the 8 steps in PR #223's body.
8. **Editor part 2:** old text beside the edit. Decide after using part 1 (same plan doc).
9. **#107**: decide whether it can close. Words can be typed into an entry that began as a
   photo since typed entries; recording into one is dropped.
10. **Voice recognition:** a diff of 15 edited entries in the Mac's Development library
    (1,801 machine words, 2026-12-27) found 1.4% changed, nearly all names and labels (LN
    heard as "ellen", #38); confidence scores do not flag the errors. Lead: a name list fed
    to the recognizer. Unchecked: whether `SpeechTranscriber` accepts contextual strings.
11. **Transcript integrity:** T8 final pass before editing, with #44, #51, #2.
12. **Design sweep:** #173, then #55, #86.
13. **#208**: Edit transcript needs work (owner, build 30 smoke; undiagnosed). The Mark voices
    half is moot: that screen is gone.
14. **Owner-only, any time:** #187 M4 acceptance gate
    (`docs/plans/2026-08-17-m4-sync-implementation-plan.md` Gate B; never run) and #189 part 1
    (one capture with live transcription on an OS 27 device).

## What Raconte is

Native SwiftUI universal app (iOS 26 + macOS 26) for private, single-user spoken-word
journaling. It replaces an older web app, now frozen, whose 36 entries migrate in later.
**Audio is ground truth; the transcript is a derived, replaceable
interpretation** — that principle drives every design choice.

**Before the old web app goes away, tell prompt-lab.** prompt-lab runs an UptimeRobot monitor
on https://recountly.org/ that pages the owner's phone. Before the Vercel deployment is removed
or the domain is allowed to lapse, post a note first so the monitor can be deleted:
`~/.claude/bin/handoff.sh append raconte-prompt-lab.md "<text>"`. (Asked by prompt-lab,
2026-12-11.)

Plan of record: `docs/native-rebuild-plan.md` (architecture, milestones, migration,
web teardown). Detailed designs in `docs/plans/`:
- `2026-07-29-m1-capture-design.md` — Milestone 1: indestructible capture (segment
  format, state machine, recovery scan, task breakdown)
- `2026-07-29-data-model-and-migration.md` — GRDB schema, CloudKit mapping, export
  package spec, Neon migration
- `2026-07-29-apple-sdk-recon.md` — SDK availability verified against installed Xcode

Milestone 1 smoke doc: `docs/m1-paranoid-tests.md` (full iPhone pass + iPad and macOS
delta passes, 32 tests total).

## Identity

- App name: **Raconte** (French, "tell!" — English *recount* comes from *raconter*)
- Bundle id: `org.pianohouseproject.raconte` (CloudKit container later:
  `iCloud.org.pianohouseproject.raconte`). `pianohouseproject.org` is the owner's
  public-facing namespace for all his work — publisher, not product. Changed 2026-07-31
  from `org.recountly.raconte`, which was product-under-product; nothing had shipped.
- Repo: github.com/nicolovejoy/raconte
- Single user (the owner). No accounts, no server. iCloud identity only (Milestone 4).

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
The app now carries `com.apple.developer.icloud-*` entitlements, which are *restricted*:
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

Hand the result over with `ditto` to **`/Applications/Raconte.app`** (the one place Spotlight
resolves "Raconte" to; never a Desktop copy, never bare `cp -R`), and verify identity with
`dwarfdump --uuid` on `Raconte.debug.dylib` — see the DerivedData/stale-build traps above.

**Then delete every other macOS `Raconte.app` on the machine, every time** (owner, 2026-09-25,
after Spotlight handed him build 21 with build 23 sitting in `/Applications`). Every local
test run and compile check leaves a same-named bundle behind, and Spotlight ranks them
alongside the real one; there were seventeen. Confirm the only hit is `/Applications`, then
launch it for him so his first look never goes through Spotlight:

📋 **COPY THE BELOW**:

```
rm -rf ~/Library/Developer/Xcode/DerivedData/Raconte-*/Build/Products/Debug/Raconte.app /tmp/raconte-*/Build/Products/Debug/Raconte.app
mdfind "kMDItemCFBundleIdentifier == 'org.pianohouseproject.raconte'" | grep -v iphone
open /Applications/Raconte.app
```

- iOS compile check: `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'generic/platform=iOS' CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build`
- iOS simulator: `-destination 'platform=iOS Simulator,name=iPhone 17'` (check `xcrun simctl list devices` for available names). Simulator builds need **no** entitlements override — they don't validate restricted entitlements against a profile.
- UI tests (simulator only — macOS needs interactive automation permission):
  `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' test`

## Working style

- Plan → implement → review via subagents, one milestone task at a time (task breakdown
  lives in the M1 design doc). Test-first for the pure core (state machine, recovery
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
- **`ContentView.swift` is rewritten by both `nav/split-view` and `m4/sync`** and the
  two will conflict on merge — expected and accepted (nav design §10); whichever
  branch merges second resolves the conflict by hand.
- **Paper screens take a `TypeRole`, never a bare text style or a size literal** (#162, PR #169).
  Apple's macOS scale runs ~30% smaller than iOS (`.caption` 10 vs 12, `.body` 13 vs 17) and
  `.dynamicTypeSize` is inert on macOS 26. `TypeRole` (`Raconte/App/TypeScale.swift`) keeps the
  semantic style on iOS and states a literal macOS point size equal to the iOS RENDERED size;
  sizes with no matching style are named `TypeScale` constants per platform.
  `TypeScaleTests.testPaperScreensCarryNoBareTextStyleOrSizeLiteral` enforces it over the twenty-two
  paper files; the capture surface (`CaptureLabel`, 7:1 floor) and `Capture/Debug` are exempt. Two
  traps: `.system(size:)` is REGULAR weight, so a role whose style carries a weight (`.headline`)
  must state it in the macOS branch; and the scan sees only EXPLICIT fonts — a `Text` with no
  `.font` still renders at Apple's macOS 13 pt, so a title that must grow needs the role stated.
- **Never put an `Image` in a macOS `Menu` label.** On macOS a `Menu`'s label discards
  SwiftUI's sizing of a resizable `Image` and paints it at intrinsic size — a 768×1024
  cover photo laid out at 768×1024 *points*, covering the whole screen and pushing the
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

<!-- SHARED-CONVENTIONS:BEGIN v=ca40cc916ccf — auto-managed, do not edit here; source: prompt-lab/workflow/claude-md-shared.md (edit + re-sync) -->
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

- **Store UTC; bucket and display days in `America/Los_Angeles`.** Implementation: `prompt-lab/web/day_helper.py`.

- **Above a command block, a plain-text label ending in a colon.** Never a bullet, dash, asterisk or number. For anything Nico pastes elsewhere, put a `================` ruler above the label and below the closing fence, outside the fence, each with a blank line before it. Loud copy targets lead the label with `📋` and bold `COPY THE BELOW`.

- **No backslash in a command block.** Write `';'` for `\;`, and one long line in place of a trailing `\`.

- **Reader-facing text lives in content or copy files, not components.** Where a repo ships French (selected-projects, ibuild4you), every string gets its translation and every English edit updates it. Glossary: `prompt-lab/workflow/localization/fr-glossary.md`.

- **A review another agent must act on is a PR comment** (`gh pr comment`). In-session reviews stay in chat. There is no devlog.md; the history DB is the session record.

- **Browser tests run headless, on Edge** (`channel: 'msedge'`). Never `headless: false`, `--headed`, `--debug`, `--ui` or `PWDEBUG` unless Nico asks in this session. For a visual check, take a screenshot or a trace. Only the Claude-in-Chrome extension drives his real Chrome.

- **WebKit on a Mac records no frames.** For local runs set `trace: { mode: 'retain-on-failure', screenshots: false }` (any mode) and leave video off. CI on Linux may keep them. `page.screenshot` is fine. Never `caffeinate -d` for this.
<!-- SHARED-CONVENTIONS:END -->
