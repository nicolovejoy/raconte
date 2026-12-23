# Reader: a typed line break and a paragraph mark are one break

Date: 2026-12-21. Branch: `fix/reader-typed-breaks`.

## Problem

The transcript editor shows an entry's text without its paragraph marks, so the owner types
blank lines where the reading view shows breaks. After saving, each such break exists twice
(the mark, and the typed `\n\n`), and the reading view shows a double gap. Worse, the typed
line break is saved as part of the next word's span (`"\n\nI"`, anchor `inherited`), whose
bounds stretch back over the pause the mark sits in. The mark now lands strictly inside that
span, and `TranscriptAttribution.placeableCutPosition` pushes it to the nearer edge. Two marks
half a second apart get pushed to opposite edges, leaving `I` as its own paragraph.

Observed on a real entry (spans from its `canonical-2.json`, text replaced here):

- `choices.` exact 5244480..5267520
- `\n\nI` inherited 5267520..5385600
- `must` exact 5385600..5394240
- paragraph marks at frames 5323200 and 5347200

Today's result: `… choices.` / `\n\nI` / `must …`. Wanted: `… choices.` / `I must …`.

## Spec

Both rules live in `Raconte/Library/TranscriptAttribution.swift` and apply to the SPAN path
only (`attribute(spans:snapped:)`). The committed/pieces path is untouched.

**Rule 1, a typed break wins the cut.** In `placeableCutPosition`, among the placeable spans
that strictly contain the frame (`frameStart < frame < frameEnd`):

- If any of them has text that BEGINS with a newline character (`\n` or `\r`), take the first
  such span and cut BEFORE it: return `(itsPosition, false)`.
- Otherwise, if any has text that ENDS with a newline character, take the first such span and
  cut AFTER it: return `(itsPosition + 1, false)`.
- Otherwise the existing nearer-edge rule over the FIRST containing span, unchanged, with
  `structuralApprox: true`.

`structuralApprox` is `false` under the two new branches: the owner typed the break, so the cut
is where he put it. A marker's own `approximate` flag still flows through unchanged.

**Rule 2, a paragraph does not carry the break's own line breaks.** In `attribute(spans:snapped:)`,
after grouping:

- For every paragraph except the FIRST group, strip its leading break: if the text's leading
  run of whitespace-and-newline characters contains a newline, remove everything up to and
  including the LAST newline in that run. Whitespace after that newline stays (`"\n\n\tAm I"`
  becomes `"\tAm I"`). A leading run with no newline is left alone.
- For every paragraph except the LAST group, strip trailing whitespace and newlines, but only
  when that trailing run contains a newline. A trailing run with no newline is left alone.
- "First" and "last" mean the first and last GROUP before the empty-text filter. A single
  group (no breaks) is therefore never trimmed, which keeps the documented invariant that a
  no-marker call reproduces `TranscriptChain.plainText` byte for byte.
- The existing `filter { !$0.text.isEmpty }` stays and runs after trimming.
- `spanRange` is not changed by trimming.
- Newlines in the INTERIOR of a paragraph are untouched.

## Global Constraints

- Swift 6 strict concurrency. `TranscriptAttribution` stays pure: no I/O, no actor, no clock.
- Do not change `attribute(committed:snapped:)`, `cutIndex(forFrame:ranges:)`, `TranscriptSplice`,
  or any stored data format. The fix is in the derived reading path only.
- Update the doc comments on `placeableCutPosition`, `spanParagraph` and
  `attribute(spans:snapped:)` so they state the new rules. Docs plain and terse.
- Every existing test in `RaconteTests` must still pass without being edited. If an existing
  test fails, stop and report it; do not change it.
- No new files (a new file would need `xcodegen generate`). Tests go in the existing
  `RaconteTests/TranscriptAttributionTests.swift`, using that file's existing fixture helpers.
- Unit tests run with exactly this command, from the repo root, in the FOREGROUND with a Bash
  timeout of 600000 ms (run `xcodegen generate` once first):

  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' -derivedDataPath "$PWD/.superpowers/dd" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" test`

  Never `CODE_SIGNING_ALLOWED=NO`. Never a derived-data path outside the checkout. For a
  faster loop add `-only-testing:RaconteTests/TranscriptAttributionTests`; the final run is the
  whole unit suite.
- Do not launch, click or automate the built app. Do not touch anything under `~/Library`.
- Commit on `fix/reader-typed-breaks`. Do not push.

### Task 1: Typed breaks win the cut, and paragraphs shed the break's line breaks

**Files:** `Raconte/Library/TranscriptAttribution.swift`,
`RaconteTests/TranscriptAttributionTests.swift`.

**Step 1, tests first.** Add these tests. Each uses `.paragraph` markers passed as snapped
markers whose `snappedFrame` equals the frame given and `approximate == false`.

A. `testTwoMarksInsideASpanThatBeginsWithANewlineMakeOneBreakBeforeIt`. Spans:
   `choices.` exact 5244480..5267520; `\n\nI` inherited 5267520..5385600; `must` exact
   5385600..5394240; `go.` exact 5394240..5402880. Marks at 5323200 and 5347200. Expect exactly
   two paragraphs with texts `choices.` and `I must go.`; the second has
   `hasApproximateBoundary == false` and `spanRange == 1..<4`; the first has `spanRange == 0..<1`.

B. `testAMarkNearerTheEndOfANewlineLeadingSpanStillCutsBeforeIt`. Same spans, one mark at
   5380000 (nearer the span's end). Expect texts `choices.` and `I must go.`.

C. `testAMarkInsideASpanThatEndsWithANewlineCutsAfterIt`. Spans: `one` exact 0..100;
   `two.\n\n` inherited 100..300; `three` exact 300..400. One mark at 120 (nearer the start).
   Expect texts `one two.` and `three`, neither approximate.

D. `testALeadingIndentAfterATypedBreakIsKept`. Spans: `one.` exact 0..100; `\n\n\tAm` inherited
   100..300; `I` exact 300..400. One mark at 200. Expect texts `one.` and `\tAm I`.

E. `testAnUnplaceableNewlineSpanSweptIntoThePrecedingParagraphIsTrimmed`. Spans: `one.` exact
   0..100; `\n\n` inherited 100..100 (zero length, not placeable); `two` exact 200..300. One
   mark at 150. Expect texts `one.` and `two`.

F. `testNoMarkersLeavesLeadingAndTrailingNewlinesAlone`. Spans: `\none` inherited 0..100;
   `two\n` inherited 100..200. No markers. Expect one paragraph whose text equals
   `TranscriptText.join(["\none", "two\n"])` exactly.

G. `testAnInteriorNewlineIsUntouchedAndTheOldNearerEdgeRuleStillApplies`. Spans: `a` exact
   0..100; `life\nlater,` inherited 100..300; `b` exact 300..400. One mark at 120. Expect texts
   `a` and `life\nlater, b`, and the second paragraph `hasApproximateBoundary == true`.

**Step 2, prove RED.** Run only `TranscriptAttributionTests` against the unmodified production
file. Record in the report which of A to G fail and with what message. A, B, C, D and E must
fail. F and G are guards and are expected to pass already; say so if they do. If any of A to E
passes before the fix, stop and report it as a concern rather than weakening or rewriting it.

**Step 3, implement** Rule 1 and Rule 2 exactly as the Spec states.

**Step 4, verify.** Run the whole unit suite with the command in Global Constraints. Report the
`Executed N tests` line. N must be exactly 7 more than the count the same command gives on the
commit before yours (get the baseline from your Step 2 run plus arithmetic, or from a run
before adding tests).

**Step 5, commit** with message
`fix: a typed line break and a paragraph mark make one break in the reading view`.
