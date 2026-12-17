# Transcript editor: photos beside the text, then old text

## Part 1: photos (build first, ships alone)
Owner, 2026-12-16: see the photos of the written journal while editing, larger screens only,
as simple as possible.

- Wide editor (850 points or more, measured on the editor) and the entry has photos: photos on
  the left, the editor on the right, half each.
- The photos are one vertical scroll, fitted to the column width, in entry order. They scroll
  separately from the text.
- Narrow editor (every iPhone in portrait, small windows) or no photos: the editor as today.
- iPhone never shows photos here, including a large iPhone in landscape.
- The text editor, saving, drafts, history and Done do not change.
- Left out: zoom, a draggable divider, a show/hide button, crop and remove. Add zoom only if
  the handwriting is hard to read at column width.

Steps:
1. Layout rule as a pure function (width, photo count, iPhone or not), tests first.
2. The photo column: pages load as they are reached, decoded at column size rather than full
   size, so a long entry does not fill memory.
3. Put it beside the existing editor. Resizing across the limit must not lose the cursor,
   the text or the draft.
4. Mac unit suite, UI tests on CI, review, then a Mac build for the owner's smoke before merge.

## Part 2: old text beside the edit (later; decide after using part 1)
When built, the left column gets a Photos / Old text switch. Original plan follows.

Mocks: https://claude.ai/artifact/UVu6M9r8HGMT5bJ5JeSuyc

### What you get
- Wide editor: old text left, your edit right, scrolling together, changed words marked on both sides as you type.
- "Hide old" / "Show old" button; the choice is remembered.
- Narrow editor (iPhone, small window): one column, as today.
- Saving, drafts, history and Done do not change.

### Assumed, correct me here
- Two columns when the editing area is 850 points or wider, measured on the editor, not the device. A large iPad in portrait with its sidebar hidden also qualifies.
- "Old" opens as the text before this edit; a menu switches to the machine transcript.
- If a draft is resumed, "old" is the last saved version, not the draft.
- "Put back" per change is left out of this version.
- Playing the audio from a spot is separate work (#137).

### Steps, each tested before the next
1. **Throwaway trial, Mac and iPad:** can the system text editor show highlights and scroll with the old text, keeping the cursor, undo and typing speed on a long entry? If not, use a small native text view (AppKit/UIKit) for the right side.
2. **Comparison engine:** pure code, word by word, tests first. Covers no change, insert, delete, replace, emoji and a very long entry. Runs off the main thread, shortly after typing pauses.
3. **Editor model:** keep the old text when the editor opens; load the machine transcript on request, and hide that choice when there is none. Tests: typing never alters the old text; an edit saved underneath the editor does not reset it.
4. **Screen:** the two columns, width rule, button and menu, using the existing paper colours and text sizes. Changes are also marked by strikethrough and underline, not colour alone. Crossing the width limit must not lose the cursor or text.
5. **Checks:** Mac unit suite; UI tests for wide, narrow and hide/show on CI, since this Mac's simulator is out of date.
6. **Review, then a Mac build** for your smoke, before merge.

### Risks
- Step 1 decides the size of the job: the current text editor scrolls on its own and shows no highlights today.
- Highlighting must never write into the saved text; a test will pin that.

### Before starting
- Merge the Edit button PR first, then branch from `main`. Build with subagents, as you asked last session.
