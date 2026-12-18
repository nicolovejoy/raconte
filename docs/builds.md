# Builds

One line per build the owner is handed, smoke or TestFlight. `N` is `CFBundleVersion`
in `project.yml`; About → App → Build shows `build N: <link date>`. Bump N and add a
line here in the same commit as the build. Not retroactive — starts at 14 (#141).

| N | date | branch / SHA | what it is |
|---|------|--------------|------------|
| 14 | 2026-09-06 | `main` `956a5bc8` | first numbered build; Mac owner smoke, 8/8 pass. #140 Discard removal, #122 finalize fix, #139/#75/#77/#47/#105 small fixes, #141 this row, #43/#51/#70 core hardening, #136 live ¶ break |
| 15 | 2026-09-06 | `main` `e2cb9289` | first TestFlight upload of the overnight slate; same source as 14, iOS. For the iPhone device smoke. |
| 16 | 2026-09-07 | `main` `cf2d95c2` | Mac owner smoke of the merged overnight slate: #150 park/refetch, #152 quarantine, #153 out-of-span glyph + one clock, #151 archive export + verifier |
| 17 | 2026-09-07 | `main` `9958c601` | Mac owner smoke of Batch A: #158 Verify archive… + parked rows (#154/#156), #159 capture tick containment + entry→journal link (#155/#148) |
| 18 | 2026-09-08 | `main` `037b9ef3` | Mac owner smoke AND iOS TestFlight upload of Batch B: #165 (#161 warning glyph, #163 Trash quarantine block, #162 partial), #166 (#106 cover lightbox, #164 live voice labels), #160 overview refresh |
| 19 | 2026-09-08 | `main` `290f696b` | Mac owner smoke of Batch C: #169 (#162 batch 1 TypeRole sweep, #168 Trash headers) |
| 20 | 2026-09-09 | `feat/157-export-scope` `91085ac3` | Mac owner smoke of PR #174 (#157 export confirmation sheet + journal-scoped export), on top of merged #172 |
| 21 | 2026-09-09 | `feat/157-export-scope` `8991de04` | Mac owner smoke (5/5) AND iOS TestFlight upload of PR #174, after the verifier `.DS_Store` fix found by build 20 smoke 4 |
| 22 | 2026-09-25 | `feat/175-backdate-seed` `24149477` | Mac owner smoke of PR #178 (#175 backdate seed on toggle-on and journal switch; #176 sidecar-write race fix) |
| 23 | 2026-09-25 | `feat/183-capture-defaults` `48adcf29` | Mac owner smoke of PR #184 (#183 capture follows the last-viewed journal; backdate toggle starts on from the journal's history), on top of merged #178/#180 |
| 24 | 2026-10-05 | `feat/183-capture-defaults` `dca3ac57` | Mac owner smoke of PR #184 after the build 23 smoke fix: the automatic backdate never turns the toggle on just to say today |
| 25 | 2026-10-06 | `main` `0ece06ec` | Mac owner smoke of merged #186 (#185 backdate sheet in paper ink — the Mac date button was white on white) |
| 26 | 2026-10-07 | `main` `8e6b94bb` | iOS TestFlight upload — first phone build since 21 (2026-09-09): #178, #180 (#134 take-another), #184, #186, #188–#193. Owner smoke of #134 decides #195's scope. |
| 27 | 2026-11-18 | `main` `6e3ba6c3` | Mac owner smoke, then iOS TestFlight upload, of everything merged since 26: #197 (#196 EXIF backdate suggestion removed), #198 (#121 image crop + rotate, inbound single-image deletion), #199 (#194 search index core, no UI; first build with GRDB). The Mac smoke also answers #189 part 1 on macOS 27. |
| 28 | 2026-11-18 | `main` `d30df8f1` | iOS TestFlight upload for the owner retest of #202 (#201: the crop handles stay 3/8 inch inside the edge of the screen). Same as 27 otherwise. No Mac build: `/Applications/Raconte.app` stays at 27. |
| 29 | 2026-11-18 | `main` `7e12a29a` | Mac owner smoke AND iOS TestFlight upload of merged #204 (#203: the crop rectangle starts 10% inset on camera shots; pinch resizes it, iOS and Mac trackpad). |
| 30 | 2026-11-19 | `main` `a193d016` | Mac owner smoke AND iOS TestFlight upload of everything merged since 29: #200 and #205 (#194 search: the Search place, and an entry opened from a result scrolls to and highlights its matches), #207 (#206: a library pick starts on the 10% inset crop rectangle, like a camera shot). First build with search UI. |
| 31 | 2026-11-19 | `fix/68-mac-picker-sheets-collapse` `d3391129` | Mac owner smoke only, from the branch before merge: the Capture Image sheet and the journal cover sheet showed no rows on the Mac (#68, found again in the build 30 smoke of #206). Same as 30 otherwise. No iOS upload: the fix is macOS-only and TestFlight stays at 30. |
| 32 | 2026-11-19 | `fix/68-mac-picker-sheets-collapse` `36f36746` | Mac owner smoke only, from the branch: the Mac crop screen draws its own Cancel, Rotate and Use (build 31 showed a blank Cancel and no Rotate). Same as 31 otherwise. No iOS upload. |
| 33 | 2026-12-05 | `main` `b9da05c7` | iOS TestFlight upload of everything merged since 30: #209 (#68 Mac picker sheets and the Mac crop screen controls; no change on iOS), #215 (#44: promotion falls back to one inherited span when the joined run text differs), #218 (#170 type hierarchy: one journal-title role, a navigation role, serif for reading only). No Mac build: `/Applications/Raconte.app` stays at 32. |
| 34 | 2026-12-05 | `feat/219-find-replace` `2a2e2ad6` | Mac owner smoke only, from the branch before merge: find and replace across transcripts (#219, PR #221), reached from the Search place. Same as 33 otherwise. No iOS upload: TestFlight stays at 33. |
| 35 | 2026-12-15 | `main` `f7e32eb2` | Mac owner smoke of `main` after PRs #221, #214 and #223: find and replace (#219), and Capture Image opening the file chooser directly (#210). Also the first build number carrying the multi-shot camera (#195), which is iOS only and needs a TestFlight upload. No iOS upload yet: TestFlight stays at 33. |
| 36 | 2026-12-15 | `fix/219-mac-find-replace-layout` `3de14f83` | Mac owner smoke only, from the branch before merge: the find and replace screen is laid out as a grouped form that scrolls (#219; build 35 showed doubled labels, centred, with no scrolling). Same as 35 otherwise. No iOS upload: TestFlight stays at 33. |
| 37 | 2026-12-16 | `feat/entry-edit-button` `a587054d` | Mac owner smoke of PRs #225 and #226 together, before #226 merges: Fix a Name, a sheet over Search that replaces the find and replace screen (#219), and an Edit button in the entry screen's toolbar. Does not contain build 36's layout fix, whose screen is deleted. No iOS upload: TestFlight stays at 33. |
| 38 | 2026-12-16 | `feat/editor-photo-column` `a7d30b09` | Mac owner smoke only, from the branch before merge: the entry's photos beside the transcript editor when it is at least 850 points wide. Same as 37 otherwise. No iOS upload: TestFlight stays at 33. |
| 39 | 2026-12-17 | `feat/entry-photo-column` `de62dd14` | Mac owner smoke only, from the branch before merge: the entry screen shows its photos beside the text, half the width, when it is at least 850 points wide; a tap opens the full-screen viewer. Same as 38 otherwise. No iOS upload: TestFlight stays at 33. |
