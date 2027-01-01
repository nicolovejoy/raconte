# Raconte: how it works

The system as it stands at build 49 (2026-12-27). Git has the history.

## The idea

A private, single-user journal. An entry is words, with optional audio and
photos, and can begin as a recording, as typing or as a photo.

- A recording is kept untouched, and its transcript can be re-derived from it.
- Nothing a human wrote is ever overwritten by a machine.
- An entry has audio only if it began as a recording. Words and photos can be
  added to any entry later; a recording cannot.

## 1. Ways in

- **The +**, on Home and in the library, is a menu of Write, Photo and Speak,
  headed by the journal the entry goes into: the one on screen, or the last used
  one from Home and All Entries.
- **Write** opens the editor with the caret in the text.
- **Photo**: makes an entry and opens the image picker (the file chooser on the
  Mac; camera or photo library on iPhone and iPad).
- **Record**: Speak in the + menu, and the Capture place.
- A new entry left with nothing in it is deleted for good, with no Trash row.
- Lists label an audio-less entry Typed, Photo or Empty where a recorded one
  shows its duration. The label is derived, not stored.

Not built: importing text or audio files.

## 2. An entry on disk

An entry is a directory. The files are the archive; the only database is the
search index, which is rebuilt from them.

```
captures/<id>/                     # id is a ULID
  manifest.json                    # machine state
  entry.json                       # human state: journal, date, trash, voices
  final/recording.m4a              # the audio, if any
  segments/…                       # raw chunks, until encoding finishes
  images/<id>.<ext>, <id>.json     # photos: original bytes and a sidecar
  transcript/
    live.jsonl                     # what the machine heard
    markers.jsonl                  # voice and paragraph taps, raw
    canonical-N.json               # the revision chain
    head.json                      # cache of "current", disposable
    draft.json                     # an edit in progress
```

- **Trash** is a 30-day soft delete, restorable, then swept. A trashed entry
  opens read-only.
- **Quarantine**: an entry whose `entry.json` cannot be parsed is listed in Trash
  under "Unreadable entries" and can be moved to `quarantine/`. Nothing is
  destroyed.
- **Metadata log**: journal moves, backdates and trash or restore are appended to
  `entry-log.jsonl`. Written and exported; no UI.

## 3. Recording

- Raw audio is appended to disk in chunks of about 20 seconds; killing the app
  loses 0.2 s at most. On stop the chunks are encoded to one m4a and deleted
  only after it is verified playable.
- Every launch runs a recovery scan that finishes whatever was interrupted. A
  recovered recording shows a banner with Keep as the default.
- The frame count is the master clock for taps, transcript timestamps and
  playback.
- Transcription is on-device and live. The live log is folded into revision 0
  at finalize, at launch and when the entry is opened.
- While recording, a switch-voice and an end-paragraph button store raw taps.
  On read, a tap snaps to the nearest silence within 0.75 s.
- The capture coordinator lives at the app root: leaving the screen does not
  stop a recording.

Smoke list: [m1-paranoid-tests.md](m1-paranoid-tests.md).

## 4. Dates

- **capturedAt**: when the entry was made. Automatic, never edited.
- **originalDate**: the date on the paper page. Optional, editable, and may be
  only a year or a month; stored as that string. The library browses by it.
- A backdate is sticky: it can be changed, never cleared by one tap.
- A new recording follows the last-viewed journal, and its backdate starts from
  that journal's history.

Ruled, partly unbuilt: [backdate precedence](plans/2026-08-03-backdate-precedence-ux.md).

## 5. Text

**Revisions.** A revision is a complete, immutable snapshot of the text. Each
names its parent and is machine (the transcriber) or human (an edit or a
revert). "Current" is computed, never stored: the newest revision on the human
side of the chain. If a revision file is unreadable, the entry is read-only.

**The editor.** Plain text, full screen, Done only. Typing goes to a draft; when
the session ends (Done, 90 s idle, a 60 minute cap or crash recovery) a human
revision is minted if the text changed. It has Find, and the entry's journal
and date. On a wide screen the entry's photos show beside the text.

**Structure is text.** A blank line starts a paragraph; `LN:` or `BN:` at the
start of a paragraph sets its voice. A revision saved from the editor is
flagged `textStructure`, and the reading view takes paragraphs and voices from
its text. An unflagged revision takes them from the recording's taps. A typed
entry's first save is a flagged human revision with no parent.

**Audio anchors.** Each span of text remembers the audio frames it came from,
graded exact, inherited or none. An edit can only lower the grade.

**History and revert.** One screen lists the chain and can revert to any machine
revision. A revert mints a new revision.

**Fix a Name.** From Search: one misspelled name corrected in every transcript,
whole words, any case, after a preview. One human revision per entry changed.

Not built:

- The final transcription pass: the canonical transcript made from the finished
  m4a and not from the live log, with editing locked until it lands.
- Old text beside the edit:
  [side-by-side editor, part 2](plans/2026-12-16-side-by-side-editor-plan.md).
- Formatting (bold, underline, bullets).

## 6. Journals

A journal is a name, an optional cover, optional voice labels and an optional
span: the date range the paper journal covers.

- Voices are a per-journal "Two voices" toggle. By default the main voice is
  italic and the other regular; labels are opt-in.
- An entry dated outside its journal's span carries a flag. It is never blocked.
- The journal's header opens its editor: name, cover, span, voice labels.

## 7. Photos

From the camera, the photo library, a file, a drop or a paste. The original
bytes are stored as they arrived, with a sidecar and a thumbnail. A photo can be
rotated and cropped. On iPhone and iPad the camera stays open for several
photos. Photos sync and export with the entry.

## 8. Navigation

One `NavigationSplitView`. The sidebar lists places: Home, Capture, one row per
journal, All Entries, Trash, Search, About.

- The app opens on Home, a bookshelf of journals with the + in its toolbar.
- On iPhone the split view collapses to a stack.
- A list pushes to an entry, which pushes to the editor or history. Selecting a
  sidebar place clears that path, so a screen holding edits commits them on the
  way out.
- Esc pops one level, and goes Home from a top-level place. A click on the
  selected sidebar row returns to its list.

In progress: [navigation actions](plans/2026-12-27-navigation-actions-plan.md).

## 9. Search

Full-text search over the current text of every entry outside Trash.

- SQLite FTS5 through GRDB, at `search/index.sqlite`. Deleting it costs a
  rebuild.
- Runs as you type: prefix match on every term, all terms required, quoted
  phrases honoured, diacritics folded.
- Results newest first, one highlighted snippet each. Filters: journal and date
  range.
- Opening a result scrolls to the match and offers previous and next.

## 10. Sync

`CKSyncEngine` to the owner's private iCloud database. Every device holds the
whole archive.

- What syncs is what a human made or said: recordings, revisions, metadata,
  taps, photos. Caches stay on the device.
- Immutable things upload once and cannot conflict. Two offline edits become
  two revisions off one parent.
- Mutable metadata is last-writer-wins, one field at a time.
- An entry arrives whole or not at all.
- Land or park, never drop: an arrival the app cannot use yet is written to
  `sync/parked.json` and re-fetched at launch and on return to the foreground.
- Trash is a synced flag. Only permanent deletion removes the record.
- A locally signed build talks to the Development database; TestFlight talks to
  Production. Each has its own library folder in the container: `Raconte` for
  Production, `Raconte-development` for Development, `Raconte-local` for a build
  that cannot sync. Nothing moves entries between them.
- A build that is not Production shows an orange strip on every screen and
  stamps its Dock icon. On the Mac the two installs are `Raconte.app`
  (TestFlight) and `Raconte Dev.app` (local); they can run side by side.
- About shows the account, last push and pull, pending changes, the last error
  and the parked list.

## 11. Export

About → Archive → Export archive… writes one directory per entry: every file,
byte for byte, plus a rendered `transcript.md`, each with a sha256, and a
manifest written last. Verify archive… reads a package back without the app's
data. Format: [export-format.md](export-format.md).

## Other docs

- [builds.md](builds.md): what each build carries.
- [testflight-deploy.md](testflight-deploy.md): uploading a build.
- `CLAUDE.md`: current state, next steps and conventions.
