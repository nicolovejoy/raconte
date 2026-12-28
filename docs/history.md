# History

Settled narrative moved out of `CLAUDE.md`: how a thing came to be, kept verbatim, newest
first. Sessions up to 2026-09-10 are in [devlog.md](devlog.md); later ones are in the history
DB (`~/.claude/prompt-history.db`).

## Build log

### What `main` carried at build 49 (moved 2026-12-27)

- `main` is at build 49 (48 plus the navigation rework's rule 4, PR #246, merged 2026-12-27;
  Mac build 49, locally signed, is in `/Applications`) and carries typed entries, part one (PR #242), the fix that makes
  Unfiled on the entry screen open the journal picker (PR #243) and New Entry opens ready
  to type (PR #245, merged 2026-12-26). The editor hang fix
  (PR #236), the New Journal create fix (PR #238) and the editor structure work (PR #237)
  merged 2026-12-23.

### The navigation rework's rule 4, as built (moved 2026-12-27)

- The navigation rework has four rules, built as four PRs in the order rule 4, rule 2,
  rule 1, rule 3. Rule 4 (ways back: Esc pops one level, a click on the selected sidebar
  row returns to its list (#244), every sheet has Done or Cancel, a trashed entry opens
  read-only, a deleted journal lands on Home) is PR #246, merged 2026-12-27 (CI green), from `feat/nav-returns`
  (worktree `.claude/worktrees/nav-returns`). Locally green on 2026-12-26: Mac unit suite
  2676, all 17 UI classes (98 tests). The PR body lists ten rulings made without the owner,
  the known iPad-keyboard gaps and 12 Mac smoke steps. No test presses Esc anywhere, and
  the Mac sidebar click is unproven: both rest on the smoke. Owner, 2026-12-26: Restore
  stays on the Trash row only. Rules 2, 1 and 3 are not yet planned.

### CI's intermittent "no simulator" failure (moved 2026-12-27)

- CI on `main`: the UI job fails intermittently in two minutes with `Unable to find a
  device matching the provided destination`. The runner then lists NO concrete simulator
  at all (only the `Any iOS Simulator Device` placeholder), so it is the runner's
  simulator service not ready, not a missing `iPhone 17`. Seen on the build 48 and 49
  pushes; the merge commit between them passed. PR #248 (merged 2026-12-27) waits for
  `simctl` to list the device first; unproven against the intermittent failure. The UI
  job took 70 minutes on both PRs that day.

### Mac TestFlight unblocked, and the environment detection fix (moved 2026-12-27)

**Mac TestFlight is unblocked** (2026-12-27): the tester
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
on PR #248 from the same base).

### PR #237's unrun Mac unit job (moved 2026-12-27)

- PR #237's last CI run never ran the Mac unit job (no runner; cancelled unrun). The suite
  passed locally on the merged tree: 2606 unit tests. CI's UI job passed on the same commit.

### Issues filed and closed in December (moved 2026-12-27)

- Filed 2026-12-21: #230 (Find in the editor), #231 (basic formatting), #232 (typed entries),
  #234 (a failed New Journal create is silent). Filed 2026-12-23: #241 (cover image removal
  needs undo).
- #219 and #170 are closed. Crop: #201, #203 and #206 are closed.
