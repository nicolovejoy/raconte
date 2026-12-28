import SwiftUI
import UniformTypeIdentifiers

/// One entry, full detail (M3 T4, phone mockup): both dates clearly labeled, journal,
/// duration, playback (the same `CapturePlayback` / `PlaybackProgressLine` machinery —
/// playback lives only here since M3 T4.5 removed it from the capture screen's recent
/// section), and the committed transcript as serif prose. Journal and backdate are
/// editable here through
/// `LibraryScreenModel`, which owns the one `EntryMetadataStore` instance both this screen
/// and the library list read and write through.
///
/// Holds its own `item` rather than reading `model.item(captureID)` directly, so the screen
/// keeps showing the entry between refreshes. `model.item(_:)` resolves an entry outside the
/// library's current filter scope too (it falls back to `allEntries`, then `trashed`) and is
/// nil only for a permanently deleted or never-scanned entry. `refresh()` adopts the model's
/// copy when it has one and otherwise keeps the last-known state.
struct EntryDetailView: View {
    let model: LibraryScreenModel
    let captureID: String
    /// #101: false for a detail pushed from the Capture place (recent-entry row /
    /// post-stop receipt) — there is no "list you came from" to page, so the
    /// controls don't render at all. Computed by ContentView from the CURRENT
    /// place's journalScope; any sidebar selection clears the path, so the value
    /// cannot go stale under an open detail.
    let pagingEnabled: Bool
    /// #101: the page turn itself — ContentView binds this to
    /// `router.replaceTopEntry(with:)`. A closure, not the router, following the
    /// established seam (`LibraryView.onCreateEntry`).
    let onPage: (String) -> Void
    /// #148: navigate to the entry's journal. Wired by `ContentView` to
    /// `router.select(.journal(id))`, which pops this screen — the same shape as
    /// `onPage`, and the same no-op default `LibraryView.onEditJournal` uses for previews.
    let onOpenJournal: (String) -> Void
    /// #194: the query's terms when this entry was opened from a Search result, else nil.
    /// Paging and `replaceTopEntry` push `.entry(id)` with none, so it never follows the
    /// owner to another entry.
    let highlight: SearchHighlight?
    /// How this screen begins. `.writing` (New Entry > Write) opens the editor once, on first
    /// appearance, and `.addingPhoto` (New Entry > Photo) the image picker; either lets an
    /// entry left with nothing in it be discarded when that editor or picker closes. Paging
    /// and Search always build `.reading`.
    let start: EntryStart

    @State private var item: EntryListItem
    /// A trashed entry can be read, played and copied from, and nothing on this screen
    /// changes it. Restore is on the Trash row.
    private var readOnly: Bool { item.isTrashed }
    @State private var playback: CapturePlayback?
    @State private var transcript = EntryTranscript(state: .absent, text: nil, degradations: [])
    /// #194: the matches of `highlight` in the loaded transcript and which one is current.
    /// Nil without a highlight, without a non-empty term, or before the transcript loads:
    /// no match bar and the plain rendering. View state for this pushed screen only.
    @State private var cursor: SearchMatchCursor?
    /// #194: the arrival scroll to the first match has happened. It happens once per screen.
    @State private var arrivedAtMatch = false
    @State private var showingTrashConfirmation = false
    /// Task 5 (#55): the `⋯` sheet gathering journal/backdate/add-image/edit/
    /// revision-history/trash. Task 6 removed the old in-body sections this duplicated —
    /// it is now their only home.
    @State private var showingInfoSheet = false
    /// The journal picker, the backdate sheet and their alerts (`EntryMetadataSheets`). The
    /// editor pushed over this screen owns its own, so the two never ask for one at once.
    @State private var metadata = EntryMetadataPresenter()
    /// One row's tap dismisses the info sheet and then, once the dismissal actually
    /// completes, opens the destination that row named — iOS needs the first
    /// presentation to finish before a second one can begin, so the follow-on flag
    /// flips in `.sheet`'s `onDismiss:`, never inline in the row's own action.
    private enum InfoSheetAction {
        case journal, backdate, addImage, editTranscript, copyTranscript, revisionHistory, trash
    }
    @State private var pendingInfoAction: InfoSheetAction?
    /// The editor is a full-screen push, not a sheet (T7 Task 4, ruling Q9). Its model is
    /// built once, in `init`, rather than inside the destination builder: a builder that
    /// re-mints it on every body evaluation would restart the editing session under the
    /// owner's cursor, and a builder that could return nothing would push a blank page
    /// (issue #32's lesson).
    @State private var showingEditor = false
    /// Set the first time a New Entry start opens the editor or the picker, so coming back
    /// from either never opens it again.
    @State private var startApplied = false
    /// True while the picker a `.addingPhoto` start opened is up. Its close is the one that
    /// may discard the entry; a picker opened later from ⋯ never does.
    @State private var startPickerOpen = false
    /// Photo writes still going. The start picker's discard waits for them: the picker can
    /// close while one is being written.
    @State private var pickWrites = InFlightWrites()
    /// A save the editor refused on its way out (Gate A Critical 1). The editor's own screen
    /// has already popped by then, so the detail screen is the only surface left that can say
    /// so — the same reason `trashFailed` lives here.
    @State private var editSaveFailed = false
    @State private var editSaveFailureReason = ""
    @State private var editorModel: TranscriptEditorModel
    /// The whole undo story (T7 Task 8, ruling Q1) — a separate pushed screen, same
    /// "built once in init" reasoning as `editorModel` above.
    @State private var showingRevisionHistory = false
    @State private var revisionHistoryModel: RevisionHistoryModel

    /// Sidecar writes that reported failure. Each names what didn't save — the same
    /// swallowed-`try?` family as `TrashView.permanentDeleteFailed`, which the owner hit
    /// on device with a "Move to Trash" that silently didn't take.
    @State private var trashFailed = false

    /// image capture plan Task 6. Fetched via `LibraryScreenModel.images(for:)`, which reads
    /// the image store directly, not from `item.images`, which holds what the last scan saw.
    @State private var images: [ImageSidecar] = []
    /// iOS: "Capture Image…" opens `ImageCapturePickerSheet`. The Mac opens the file chooser
    /// directly (#210, `showingDirectImagePick`); `ImagePickRoute.captureImage` picks which.
    @State private var showingImagePicker = false
    @State private var showingDirectImagePick = false
    /// The direct pick's framing step or its failure alert is up.
    @State private var directPickCovering = false
    @State private var showingImageViewer = false
    @State private var viewerIndex = 0
    /// The reading area's own width, for `EditorPhotoRule`: the same measure the editor uses,
    /// so the photos are the same size on both screens.
    @State private var readingWidth: CGFloat = 0
    /// Where the photo column is scrolled to. The transcript editor's column shares it, so
    /// the pencil and Done leave the photos where they were.
    @State private var photoPlace: PhotoColumnPlace?

    /// image capture plan Task 9. `.onDrop`'s highlight while a drag hovers this
    /// screen — cosmetic only, no logic depends on it.
    @State private var imageDropTargeted = false
    /// Shared by a failed drop and a failed paste (`ImageDropSource.extract` returned
    /// nil, or `addImage` itself failed) — same copy `ImageCapturePickerSheet.pickError`
    /// already shows for its own decode failures, since this is the same failure mode
    /// reached a different way.
    @State private var imageAddFailed = false

    @Environment(\.dismiss) private var dismiss

    @MainActor
    init(model: LibraryScreenModel, item: EntryListItem,
         pagingEnabled: Bool, onPage: @escaping (String) -> Void,
         onOpenJournal: @escaping (String) -> Void = { _ in },
         highlight: SearchHighlight? = nil,
         start: EntryStart = .reading) {
        self.model = model
        self.captureID = item.captureID
        self.pagingEnabled = pagingEnabled
        self.onPage = onPage
        self.onOpenJournal = onOpenJournal
        self.highlight = highlight
        self.start = start
        _item = State(initialValue: item)
        _editorModel = State(initialValue: TranscriptEditorModel(captureID: item.captureID,
                                                                 store: model))
        _revisionHistoryModel = State(initialValue: RevisionHistoryModel(captureID: item.captureID,
                                                                          store: model))
    }

    var body: some View {
        ScrollViewReader { proxy in
            scrollContent
                // #194: pinned, not in the scroll: the current match is scrolled into view,
                // and a bar in the content would scroll away from it.
                .safeAreaInset(edge: .top) {
                    if let cursor { matchBar(cursor, proxy: proxy) }
                }
                .safeAreaInset(edge: .bottom) {
                    // Playback is omitted entirely for an image-only entry (no `.task`-loaded
                    // audio to play), not merely disabled — same rule as before, just pinned
                    // to the bottom of the screen instead of living in the scroll content.
                    if Self.playbackSectionVisible(hasAudio: item.hasAudio) {
                        playbackBar
                    }
                }
                // #194: one scroll, when the first cursor lands. After that only ‹ and ›
                // scroll: `.task` re-runs on every return from the editor, revision history
                // and must not take the owner away from where he was reading.
                .onChange(of: cursor != nil) { _, landed in
                    guard landed, !arrivedAtMatch, let cursor else { return }
                    arrivedAtMatch = true
                    scrollToCurrentMatch(proxy, cursor)
                }
                .task { await refresh() }
        }
        #if os(iOS)
        // #101: swipe left = next (page forward, older), right = previous.
        // `.simultaneousGesture` because a plain `.gesture` loses to the
        // ScrollView's own pan; the horizontal-dominance guard keeps ordinary
        // vertical scrolling from ever paging. NOT UI-tested (repo memory:
        // simulator gestures ≠ device gestures) — owner-smoked on device;
        // the buttons above are the tested path through the same page(to:).
        .simultaneousGesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard abs(dx) > abs(dy) * 1.5 else { return }
                    page(to: dx < 0 ? nextEntryID : previousEntryID)
                }
        )
        #endif
        // image capture plan Task 9: drag-and-drop onto the whole detail screen, not
        // just the images strip — matches the design doc ("drag-and-drop onto the entry
        // detail screen"). Left cross-platform, ungated by `#if os(macOS)`: SwiftUI's
        // `.onDrop` compiles and is documented to work on iPadOS with no extra code in
        // the common case (design doc, "iPad drag-and-drop"), and there is no iPad
        // simulator in this environment to verify it live — so this is written once,
        // for both platforms, rather than force-gated to macOS only and then untested
        // either way.
        .onDrop(of: [.image], isTargeted: $imageDropTargeted, perform: handleImageProviders)
        .overlay {
            if imageDropTargeted && !readOnly {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        #if os(macOS)
        // Paste is scoped to this screen having focus, not app-wide — a `.commands`
        // scene modifier (the pattern `RaconteCommands` uses for the Mac menu bar)
        // would fire regardless of which screen is showing, which is wrong for an
        // action that only makes sense on an open entry. `.onPasteCommand` is SwiftUI's
        // per-view paste hook: it wires into the Edit menu's Paste item and ⌘V for
        // free, scoped to whichever view has it attached, with no `NSPasteboard` read
        // of our own to write and no new Sendable surface to reason about — this
        // codebase has no existing `NSPasteboard`/⌘V precedent (checked), so this is
        // the minimal idiomatic mechanism SwiftUI offers rather than an invented one.
        // macOS-only per the design doc; `JournalCoverPickerSheet`'s `#if os(iOS)` /
        // `#else` split is the precedent for gating a platform-only affordance this way.
        .onPasteCommand(of: [.image]) { providers in
            _ = handleImageProviders(providers)
        }
        #endif
        .onEscape(enabled: isOnTop) { dismiss() }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .principal) { navigationTitleView }
            // One tap from reading to editing: the find-and-edit path out of Search (#219).
            if !readOnly {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingEditor = true
                    } label: {
                        Label(EntryAction.edit.title, systemImage: EntryAction.edit.systemImage)
                    }
                    .accessibilityIdentifier("detail.toolbarEdit")
                }
            }
            // Task 5 (#55): the `⋯` sheet — placed before the paging chevrons so it
            // reads leading-to-trailing as "more about this entry, then page".
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingInfoSheet = true
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("detail.moreButton")
            }
            // #101: chevrons match the vertical list — up = previous (newer),
            // down = next (older). Rendered only when there is a list to page
            // (design: scope gate); disabled at the ends (decision 2).
            if pagingEnabled {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        page(to: previousEntryID)
                    } label: {
                        Label("Previous Entry", systemImage: "chevron.up")
                    }
                    .disabled(previousEntryID == nil)
                    .accessibilityIdentifier("detail.previousEntry")

                    Button {
                        page(to: nextEntryID)
                    } label: {
                        Label("Next Entry", systemImage: "chevron.down")
                    }
                    .disabled(nextEntryID == nil)
                    .accessibilityIdentifier("detail.nextEntry")
                }
            }
        }
        .navigationDestination(isPresented: $showingEditor) {
            // `discardsIfUntouched` is a value, not a closure: the editor must not hold
            // anything that captures this screen (the Mac hang, build 42).
            TranscriptEditorView(model: editorModel, library: model, captureID: captureID, item: $item,
                                 images: images, photoPlace: $photoPlace,
                                 discardsIfUntouched: start.discardsIfUntouched)
        }
        // New Entry opens straight into the editor, or the picker for Photo. Once only: this
        // `.task` runs again on every return to this screen, and the latch keeps it from
        // reopening either.
        .task {
            guard !startApplied else { return }
            switch readOnly ? .reading : start {
            case .reading:
                return
            case .writing:
                startApplied = true
                showingEditor = true
            case .addingPhoto:
                startApplied = true
                startPickerOpen = true
                openImagePicker()
            }
        }
        // The editor writes through the store directly and deliberately does NOT rescan on
        // every debounce fire; the library rows catch up once, here, when it closes.
        .onChange(of: showingEditor) { _, shown in
            guard !shown else { return }
            Task {
                // BEFORE the reload, not after: on Back the editor's own `onDisappear` starts
                // its close concurrently, and a rescan that overtook it would re-render the
                // PRE-edit transcript — the owner backs out and watches the edit vanish, with
                // the stale-draft sweep no help (it will not touch a seconds-old draft).
                // `finishIfNeeded()` is idempotent, so whichever path gets here first wins and
                // the other is a no-op.
                let saved = await editorModel.finishIfNeeded()
                if !saved, let reason = editorModel.unreportedSaveFailure {
                    editSaveFailureReason = reason
                    editorModel.acknowledgeSaveFailure()
                    editSaveFailed = true
                }
                // A new entry left with nothing in it is not kept. Only after a save that
                // went through: a refused save may still hold words on screen. The editor's
                // own `onDisappear` asks the same thing for a pop that skips this handler;
                // the model runs one discard per entry, so both hear the same answer. Not
                // when the editor is showing again: that would delete the entry under it.
                if saved, !showingEditor, await discardIfUntouched() { return }
                await model.rescan()
                await refresh()
            }
        }
        .navigationDestination(isPresented: $showingRevisionHistory) {
            RevisionHistoryView(model: revisionHistoryModel)
        }
        // A revert changes `current` — refresh once the panel closes so the transcript
        // section shows what reverting actually landed.
        .onChange(of: showingRevisionHistory) { _, shown in
            guard !shown else { return }
            Task {
                await model.rescan()
                await refresh()
            }
        }
        // No `deinit` on `CapturePlayback` stops the audio, and a `@State` value outlives
        // the pop by however long SwiftUI holds it — without this, backing out of a
        // playing entry keeps playing.
        .onDisappear { playback?.stop() }
        // Task 5 (#55): outer ScrollView level, never a Form/List Section (repo
        // memory: a `.sheet` on a Section silently never presents on iOS 26).
        .sheet(isPresented: $showingInfoSheet, onDismiss: performPendingInfoAction) {
            EntryInfoSheet(
                item: item,
                readOnly: readOnly,
                onJournal: { pendingInfoAction = .journal; showingInfoSheet = false },
                onBackdate: { pendingInfoAction = .backdate; showingInfoSheet = false },
                onAddImage: { pendingInfoAction = .addImage; showingInfoSheet = false },
                onEditTranscript: { pendingInfoAction = .editTranscript; showingInfoSheet = false },
                onCopyTranscript: transcript.copyText == nil ? nil : { pendingInfoAction = .copyTranscript; showingInfoSheet = false },
                onRevisionHistory: { pendingInfoAction = .revisionHistory; showingInfoSheet = false },
                onTrash: { pendingInfoAction = .trash; showingInfoSheet = false }
            )
        }
        .modifier(EntryMetadataSheets(presenter: metadata, model: model,
                                      item: item, idPrefix: "detail", onChanged: refresh))
        #if os(iOS)
        // `onDismiss` runs once the sheet is down. A photo may still be on its way to disk
        // then; `startPickerClosed` waits for every write before it asks about the discard.
        .sheet(isPresented: $showingImagePicker, onDismiss: startPickerClosed) { imagePickerSheet }
        #endif
        // #210: the Mac's "Capture Image…" goes straight to the file chooser; each pick's
        // framing step and the failure alert present from this screen.
        .directImagePick(isPresented: $showingDirectImagePick, source: .files) { data, type in
            await addPickedImage(data: data, type: type)
        } onFinish: {
            startPickerClosed()
        } onCoveringChange: { directPickCovering = $0 }
        // `fullScreenCover` doesn't exist on macOS — a large `.sheet` is this
        // platform's equivalent "full-screen" presentation for the viewer.
        #if os(iOS)
        .fullScreenCover(isPresented: $showingImageViewer) { imageViewer }
        #else
        .sheet(isPresented: $showingImageViewer) { imageViewer }
        #endif
        .confirmationDialog(EntryAction.trashConfirmationOne,
                            isPresented: $showingTrashConfirmation,
                            titleVisibility: .visible) {
            Button(EntryAction.moveToTrash.title, role: .destructive) { moveToTrash() }
                .accessibilityIdentifier("detail.confirmTrash")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can restore it from the Trash for \(TrashPolicy.retentionDays) days.")
        }
        .alert(EntryAction.trashFailedOne, isPresented: $trashFailed) {
            Button("OK") { trashFailed = false }
        } message: {
            Text("The change didn’t save. Try again.")
        }
        .alert("Your edit didn’t save", isPresented: $editSaveFailed) {
            // Offered first because it is the only thing that recovers the words: the editor
            // model lives as long as this screen, so re-entering still has them (`open()`
            // preserves unsaved text). Leaving this entry is what loses them.
            Button("Back to my edit") { showingEditor = true }
            Button("Not now", role: .cancel) {}
        } message: {
            // This copy is only true because `open()` keeps unsaved words on re-entry even
            // when the entry has become read-only — otherwise the button offered here would
            // be the thing that erased them (re-review Important).
            Text("\(editSaveFailureReason)\n\nYour words are still here, unsaved. Reopen the "
                 + "editor to see them and try again — they’ll be lost if you leave this entry.")
        }
        .alert("Couldn’t Use That Photo", isPresented: $imageAddFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    /// Nothing is pushed over or presented over this screen, so Esc is this screen's. A new
    /// sheet, alert, cover or push on this screen belongs in this list.
    private var isOnTop: Bool {
        let covered = showingEditor || showingRevisionHistory || showingInfoSheet
            || metadata.isPresenting || showingImagePicker || showingDirectImagePick
            || directPickCovering || showingImageViewer || showingTrashConfirmation
        let alerting = trashFailed || editSaveFailed || imageAddFailed
        return !covered && !alerting
    }

    /// The scrolling column. Out of `body` so the `ScrollViewReader` around it stays
    /// within the type-checker's budget.
    private var scrollContent: some View {
        // The same split as the transcript editor, so Done does not move or resize the
        // photos. The stack is always here and only the photos come and go, so the reading
        // scroll keeps its place when a resize crosses the limit.
        HStack(spacing: 0) {
            if showsPhotoColumn {
                EditorPhotoColumn(library: model, captureID: captureID, images: images,
                                  scope: "entryDetail", place: $photoPlace) { index in
                    viewerIndex = index
                    showingImageViewer = true
                }
                .frame(maxWidth: .infinity)
            }
            readingScroll
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { readingWidth = $0 }
    }

    private var showsPhotoColumn: Bool {
        EditorPhotoRule.showsPhotos(editorWidth: readingWidth, photoCount: images.count,
                                    isPhone: EditorPhotoRule.isPhone)
    }

    private var readingScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // #148: which journal this is. Coming from All Entries, search or a
                // receipt card there was nothing on screen that said. Pulled out to its
                // own computed property (like `imagesSection`/`transcriptSection` below)
                // — inlined here, the compiler timed out type-checking this VStack.
                journalRow

                // #71: flagged, never blocked (owner ruling 4) — a quiet sentence only,
                // never a gate on any control. `isDatedOutsideJournalSpan` already
                // implies `item.journal?.span != nil`, but the `let` keeps this honest
                // about the sentence's only inputs.
                if item.isDatedOutsideJournalSpan, let journal = item.journal {
                    Text(outOfSpanSentence(journal: journal))
                        .font(TypeRole.body.font)
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityIdentifier("detail.outOfSpan")
                }

                if readOnly {
                    Text("In the Trash. Restore it to make changes.")
                        .font(TypeRole.footnote.font)
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityIdentifier("detail.trashedNotice")
                }

                // Task 6 (#55): images strip first (only when non-empty), transcript
                // immediately after — no header row, no date/journal/trash sections;
                // all of that now lives in the `⋯` info sheet (`EntryInfoSheet`).
                // Playback moved out of the scroll entirely (below, pinned via
                // `.safeAreaInset`), so this VStack no longer decides whether it shows.
                imagesSection
                transcriptSection
            }
            .padding(24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Both loads are off the main actor: the transcript is an O(records) parse and
    /// `CapturePlayback`'s convenience init walks the whole captures tree. Opening an
    /// entry used to do both synchronously while the screen was on screen.
    private func refresh() async {
        if let latest = model.item(captureID) { item = latest }
        // T7 prereq #41 (fix round 1: Important 1 + 2, one fix): a draft-free capture —
        // the overwhelmingly common case — must never hop the revision-store actor
        // before the read below, so it can't queue behind an in-flight launch corpus
        // walk (the exact regression the T6c comment three lines down already warns
        // about). Only when a draft exists does this pay the actor cost, and then it
        // promotes BEFORE closing: closing first would mint a `.userEdit` that
        // permanently blocks the `.machineLive` baseline from ever entering the chain
        // (`promoteIfNeeded` skips unconditionally once any canonical file exists). See
        // `LibraryScreenModel.recoverStaleDraftBeforeRead`.
        await model.recoverStaleDraftBeforeRead(captureID)
        transcript = await model.transcript(for: captureID)
        rebuildCursor()
        // T6c: promote AFTER the first read, not before — `promoteCorpus()` runs the
        // whole corpus with no yield on the actor, so promoting first would make
        // opening an entry during the launch pass block on the entire walk (review
        // finding 3). The read above already shows the live.jsonl-fallback text
        // immediately; only re-read (and only pay the promote cost) when this specific
        // capture actually gets a fresh canonical revision out of it.
        if case .promoted = await model.promoteIfNeeded(captureID) {
            transcript = await model.transcript(for: captureID)
            rebuildCursor()
        }
        if playback == nil {
            playback = await CapturePlayback.load(capturesRoot: model.capturesRoot,
                                                  captureID: captureID)
        }
        images = await model.images(for: captureID)
    }

    // MARK: #194 search matches

    /// Call right after every `transcript =`, in the same main-actor turn, never after an
    /// await: the prose and the ranges that mark it must change together. Prose drawn with
    /// the previous cursor's ranges would mark the wrong words. Kept when the words are the
    /// same, so the owner's place survives a refresh (`SearchMatchCursor.refreshed`).
    private func rebuildCursor() {
        cursor = SearchMatchCursor.refreshed(cursor, highlight: highlight,
                                             paragraphTexts: Self.searchParagraphTexts(Self.transcriptDisplay(transcript)))
    }

    /// SwiftUI cannot scroll to a character. A paragraph is centred. The single text (every
    /// entry never voice-marked) is one view, so it is scrolled by a fractional anchor: the
    /// match's place in the text (Ruling 37). `scrollTo` lines the text's point at that
    /// fraction up with the viewport's point at the same fraction, which puts the match
    /// roughly on screen for evenly wrapped prose. An approximation, not a measurement.
    private func scrollToCurrentMatch(_ proxy: ScrollViewProxy, _ cursor: SearchMatchCursor) {
        guard let paragraph = cursor.currentParagraph else { return }
        let anchor: UnitPoint
        if case .plain = Self.transcriptDisplay(transcript) {
            anchor = UnitPoint(x: 0.5, y: cursor.currentMatchFraction ?? 0)
        } else {
            anchor = .center
        }
        withAnimation {
            proxy.scrollTo(Self.paragraphScrollID(paragraph), anchor: anchor)
        }
    }

    /// ‹ or ›: move the current match and bring it into view. The moved value is scrolled
    /// to directly, not read back from `cursor`.
    private func moveMatch(_ proxy: ScrollViewProxy, _ move: (inout SearchMatchCursor) -> Void) {
        guard var moved = cursor else { return }
        move(&moved)
        cursor = moved
        scrollToCurrentMatch(proxy, moved)
    }

    private static func paragraphScrollID(_ index: Int) -> String { "para.\(index)" }

    /// Paragraph `index`'s prose with its matches marked, the current one stronger; nil
    /// with no cursor, where the prose renders as it always has.
    private func highlightedProse(_ text: String, paragraph index: Int) -> AttributedString? {
        guard let cursor else { return nil }
        return TranscriptHighlighter.attributed(text, matches: cursor.matches(inParagraph: index),
                                                current: cursor.currentIndexWithin(index))
    }

    /// `‹ 1 of 4 ›` above the prose.
    private func matchBar(_ cursor: SearchMatchCursor, proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 4) {
            Button {
                moveMatch(proxy) { $0.previous() }
            } label: {
                matchStepLabel("Previous Match", systemImage: "chevron.left")
            }
            .disabled(cursor.total == 0)
            .accessibilityIdentifier("detail.search.previous")

            Text(cursor.label)
                .font(TypeRole.label.font)
                .monospacedDigit()
                .foregroundStyle(InkTone.inkSecondary.color)
                .accessibilityIdentifier("detail.search.count")

            Button {
                moveMatch(proxy) { $0.next() }
            } label: {
                matchStepLabel("Next Match", systemImage: "chevron.right")
            }
            .disabled(cursor.total == 0)
            .accessibilityIdentifier("detail.search.next")

            Spacer(minLength: 0)
        }
        .buttonStyle(.plain)
        // The 44 pt buttons are the bar's height; the inset puts the first glyph near the
        // prose's 24 pt margin.
        .padding(.horizontal, 10)
        .background(InkTone.paperInset.color)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(InkTone.hairline.color)
                .frame(height: 1)
        }
    }

    /// A ‹ or › glyph in a 44 pt square. Under `.plain` the tap target is the label, so
    /// without the frame and the shape it was the glyph alone. The title is the
    /// accessibility label.
    private func matchStepLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .labelStyle(.iconOnly)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    // MARK: #101 paging

    /// Live list order, not a push-time snapshot (design decision 4): identical
    /// within an unchanged session, and the only truth that never navigates to a
    /// deleted entry after a rescan.
    private var pagingOrderedIDs: [String] { model.items.filter { !$0.isTrashed }.map(\.captureID) }

    private var previousEntryID: String? {
        guard pagingEnabled else { return nil }
        return EntryPager.neighborID(of: captureID, in: pagingOrderedIDs, direction: .previous)
    }

    private var nextEntryID: String? {
        guard pagingEnabled else { return nil }
        return EntryPager.neighborID(of: captureID, in: pagingOrderedIDs, direction: .next)
    }

    private func page(to targetID: String?) {
        guard let targetID else { return }
        onPage(targetID)
    }

    // MARK: - Dates

    /// The nav title text (owner ask 2026-08-14, issue #48 follow-up): weekday +
    /// abbreviated date when the backdate is day-precision, otherwise just the date —
    /// `EntryListItem.weekdayText` already enforces that precision rule (nil for
    /// coarser backdates and for un-backdated entries), so this is pure composition,
    /// no new logic. Moved up here from a standalone caption row so the weekday reads
    /// "up there" next to the date instead of buried below the (now-removed) redundant
    /// "Entry date" row that repeated what the title already said.
    static func navigationTitleText(for item: EntryListItem) -> String {
        let dateText = item.formattedEffectiveDate()
        guard let weekday = item.weekdayText() else { return dateText }
        return "\(weekday), \(dateText)"
    }

    /// The nav title doubles as the backdate-edit affordance once a backdate is set —
    /// the same tap-to-edit rule issue #49 gave the old "Entry date" row, moved here.
    /// `.accessibilityElement(children: .combine)` + an explicit label on the element
    /// boundary is required to keep this one activatable element instead of iOS
    /// flattening/auto-deriving a label (the Task 6 VoiceOver comment further down in
    /// this file documents the same failure mode).
    @ViewBuilder
    private var navigationTitleView: some View {
        let text = Self.navigationTitleText(for: item)
        if item.isBackdated && !readOnly {
            Text(text)
                .font(TypeRole.headline.font)
                .contentShape(Rectangle())
                .onTapGesture { metadata.openBackdate(for: item) }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Entry date, \(text)")
                .accessibilityIdentifier("detail.originalDate")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Edit backdate")
        } else {
            Text(text)
                .font(TypeRole.headline.font)
                .accessibilityIdentifier("detail.originalDate")
        }
    }

    /// Task 5 (#55): fires from `EntryInfoSheet`'s `onDismiss:`, once the sheet's own
    /// dismissal has actually completed — SwiftUI on iOS needs that before a second
    /// presentation (the editor push, the backdate/image sheets, or the trash/journal
    /// dialogs) can begin. Pushed destinations don't strictly need the wait but go
    /// through the same switch for one uniform path (brief note).
    private func performPendingInfoAction() {
        guard let action = pendingInfoAction else { return }
        pendingInfoAction = nil
        switch action {
        case .journal: metadata.openJournalPicker()
        case .backdate: metadata.openBackdate(for: item)
        case .addImage:
            // Only the start's own picker may discard; a picker the owner opens later never
            // does, whatever became of the first one's close.
            startPickerOpen = false
            openImagePicker()
        case .editTranscript: showingEditor = true
        case .copyTranscript: if let text = transcript.copyText { Clipboard.copy(text) }
        case .revisionHistory: showingRevisionHistory = true
        case .trash: showingTrashConfirmation = true
        }
    }

    /// The iOS picker sheet, or the Mac's file chooser straight away.
    private func openImagePicker() {
        switch ImagePickRoute.captureImage(isMac: ImagePickRoute.isMac) {
        case .sheet: showingImagePicker = true
        case .direct: showingDirectImagePick = true
        }
    }

    /// The picker closed, cancelled or not. Only the one a Photo start opened may discard
    /// the entry; an entry that received a photo is not untouched, and the model says so.
    private func startPickerClosed() {
        guard startPickerOpen else { return }
        startPickerOpen = false
        Task {
            await pickWrites.idle()
            await discardIfUntouched()
        }
    }

    /// A new entry left with nothing in it is not kept: discard it and leave its screen.
    /// Returns true when the entry is gone. The model judges "untouched"; an entry opened
    /// any way other than New Entry is never asked about.
    @discardableResult
    private func discardIfUntouched() async -> Bool {
        guard start.discardsIfUntouched, await model.discardUntouchedEntry(captureID) else {
            return false
        }
        dismiss()
        return true
    }

    // MARK: - Playback

    /// Task 6 (#55): pinned via `.safeAreaInset(edge: .bottom)` in `body` rather than
    /// scrolling with the rest of the content — the owner's #55 complaint was that with
    /// the play bar and images in-flow, the transcript started below the fold. Padded
    /// like an inset card (`InkTone.paperInset.color`) with a hairline divider on top so
    /// it reads as a distinct, fixed control strip rather than the last scrolled item.
    private var playbackBar: some View {
        HStack(spacing: 12) {
            Button(action: togglePlayback) {
                Image(systemName: (playback?.isPlaying ?? false) ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: TypeScale.detailPlayGlyph))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail.play")

            if let playback {
                PlaybackProgressLine(playback: playback, idPrefix: "detail")
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 20)
        .background(InkTone.paperInset.color)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(InkTone.hairline.color)
                .frame(height: 1)
        }
    }

    private func togglePlayback() {
        guard let playback else { return }
        if playback.isPlaying { playback.pause() } else { playback.play() }
    }

    // MARK: - Images

    /// Whether `playbackSection` renders at all — pure, no I/O, no `@State` reads
    /// (image capture plan Task 6 brief's suggested "which section shows first" test
    /// seam). Reading the answer off `item` directly, rather than waiting on
    /// `playback`'s own async load, means the play button never has to flash in for one
    /// frame on an entry that has no audio at all.
    ///
    /// The caller passes `EntryListItem.hasAudio`, **never `durationSeconds > 0`**
    /// (final-review I3): a verified `.m4a` whose manifest lost its `durationFrames`
    /// scans as zero seconds but plays fine, and gating on the duration made the play
    /// button vanish for it. See `EntryListItem.hasAudio` for the full argument.
    static func playbackSectionVisible(hasAudio: Bool) -> Bool { hasAudio }

    /// Task 6 (#55): whether the images strip renders at all. Pure, same reasoning as
    /// `playbackSectionVisible` above — a name a test can call
    /// directly. "Add Image…" moved to the info sheet, so there is no in-body affordance
    /// left to keep an empty section around for; an entry with no images now shows
    /// nothing here at all, and images become the primary, first content the moment
    /// there are any.
    ///
    /// The strip steps aside when the photos have their own column beside the text.
    static func imagesStripVisible(imageCount: Int, photoColumnShown: Bool) -> Bool {
        imageCount > 0 && !photoColumnShown
    }

    /// Whether an entry with no words offers Write in place of the plain "not
    /// transcribed" / "no speech" line. Only an entry with no audio: one with audio keeps
    /// those lines. Photos or not makes no difference.
    static func writeInviteVisible(hasAudio: Bool) -> Bool {
        !hasAudio
    }

    /// #71's sentence, broken out of the view body: a single nested string-interpolation
    /// expression inline in `Text(...)` blew the type-checker's time budget.
    private func outOfSpanSentence(journal: Journal) -> String {
        var sentence = "Dated outside \(journal.name)'s range"
        if let span = journal.span {
            sentence += " (\(span.formatted()))"
        }
        sentence += "."
        return sentence
    }

    /// #148: the accessibility label for `journalRow`'s link, broken out of the view body
    /// for the same reason as `outOfSpanSentence` above — an inline string interpolation
    /// blew the type-checker's time budget once combined with the rest of this VStack.
    private func journalLinkAccessibilityLabel(journal: Journal) -> String {
        "In \(journal.name)"
    }

    /// #148: which journal this entry is in — a Button, not a NavigationLink, since the
    /// destination is a sidebar PLACE and `select` clears the detail path on the way
    /// there. Pulled out of `body` for the same time-budget reason as `imagesSection`.
    @ViewBuilder
    private var journalRow: some View {
        if let journal = item.journal {
            Button {
                onOpenJournal(journal.id)
            } label: {
                Label(journal.name, systemImage: "book.closed")
                    .font(TypeRole.secondary.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail.journalLink")
            .accessibilityLabel(journalLinkAccessibilityLabel(journal: journal))
            .accessibilityHint("Opens the journal")
        } else if item.hasDanglingJournal {
            Text("Journal missing")
                .font(TypeRole.secondary.font)
                .foregroundStyle(InkTone.inkSecondary.color)
                .accessibilityIdentifier("detail.journalMissing")
        } else if readOnly {
            Label("Unfiled", systemImage: "book.closed")
                .font(TypeRole.secondary.font)
                .foregroundStyle(InkTone.inkSecondary.color)
                .accessibilityIdentifier("detail.journalUnfiled")
        } else {
            // A button, like the journal name above: an unfiled entry is filed from
            // here, through the same picker the editor and the info sheet open.
            Button {
                metadata.openJournalPicker()
            } label: {
                Label("Unfiled", systemImage: "book.closed")
                    .font(TypeRole.secondary.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail.journalUnfiled")
            .accessibilityHint("Chooses a journal")
        }
    }

    @ViewBuilder
    private var imagesSection: some View {
        if Self.imagesStripVisible(imageCount: images.count, photoColumnShown: showsPhotoColumn) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(images.enumerated()), id: \.element.id) { index, sidecar in
                        ImageThumbnailView(model: model, captureID: captureID, sidecar: sidecar)
                            .frame(width: 80, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                viewerIndex = index
                                showingImageViewer = true
                            }
                            .accessibilityIdentifier("entryDetail.images.thumbnail.\(sidecar.id)")
                            .accessibilityLabel("Image \(index + 1) of \(images.count)")
                            .accessibilityAddTraits(.isButton)
                    }
                }
            }
            .accessibilityIdentifier("entryDetail.images.strip")
        } else {
            EmptyView()
        }
    }

    #if os(iOS)
    private var imagePickerSheet: some View {
        ImageCapturePickerSheet { data, type in
            await addPickedImage(data: data, type: type)
        }
    }
    #endif

    /// The one place that calls `LibraryScreenModel.addImage` — shared by the iOS picker
    /// sheet's `onPick` (Task 6), the Mac's direct file pick (#210) and drag-and-drop /
    /// paste (`handleImageProviders`, Task 9), so every way an image arrives ends at this one
    /// write path.
    ///
    /// Adding an image never touches the entry's backdate (#196): the EXIF-prefilled
    /// backdate sheet that used to open here interrupted every camera shot in a
    /// take-another run with "backdate to today?", and the owner never asked for it.
    private func addPickedImage(data: Data, type: UTType) async -> Bool {
        pickWrites.begin()
        defer { pickWrites.end() }
        let succeeded = await model.addImage(captureID, data: data, sourceUTType: type.identifier)
        if succeeded { await refresh() }
        return succeeded
    }

    /// The data-extraction + write step shared by `.onDrop` and `.onPasteCommand`
    /// (image capture plan Task 9). Returns `true`/`false` synchronously per SwiftUI's
    /// `.onDrop` contract (whether this drop was ACCEPTED — i.e. at least one provider
    /// looks like an image — not whether the eventual add succeeded, which the async
    /// `Task` below resolves after this call already returned); `.onPasteCommand`'s own
    /// signature has no return value to feed, so its call site just discards it.
    /// `ImageDropSource.extract` does the actual `NSItemProvider` -> `(Data, UTType)`
    /// work — the same pure step `ImageDropSourceTests` pins directly — and
    /// `addPickedImage` above is the same write path `imagePickerSheet` already uses.
    private func handleImageProviders(_ providers: [NSItemProvider]) -> Bool {
        // A trashed entry takes no dropped or pasted photo.
        guard !readOnly,
              providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) else {
            return false
        }
        Task {
            if let (data, type) = await ImageDropSource.extract(from: providers) {
                if !(await addPickedImage(data: data, type: type)) { imageAddFailed = true }
            } else {
                imageAddFailed = true
            }
        }
        return true
    }

    private var imageViewer: some View {
        ImageFullScreenViewer(model: model, captureID: captureID, images: images,
                              selectedIndex: viewerIndex, onRemove: { sidecar in
            await model.removeImage(captureID, imageID: sidecar.id)
            await refresh()
        }, onReplace: { sidecar, data in
            let ok = await model.replaceImage(captureID, imageID: sidecar.id, data: data)
            if ok { await refresh() }
            return ok
        }, readOnly: readOnly)
    }

    // MARK: - Transcript

    /// The transcript section's rendering decision, factored out of the view (T7 plan
    /// step 3) so it's unit-testable without a snapshot harness: SwiftUI body rendering
    /// isn't otherwise reachable from `RaconteTests`. `transcriptSection` below is a
    /// thin `switch` over this with no logic of its own.
    enum TranscriptDisplay: Equatable {
        case absent
        case unreadable
        case empty
        case plain(String)
        case attributed([TranscriptAttribution.Paragraph])
    }

    /// Pure: no I/O, no `Environment`, no `@State` reads. Paragraphs win over plain text
    /// whenever they exist — the loader already collapses "markers with no transcript"
    /// to `paragraphs == nil` (hazard 4), so a non-empty `paragraphs` here always means
    /// there is something to show.
    static func transcriptDisplay(_ transcript: EntryTranscript) -> TranscriptDisplay {
        switch transcript.state {
        case .absent:
            return .absent
        case .unreadable:
            return .unreadable
        case .present:
            if let paragraphs = transcript.paragraphs, !paragraphs.isEmpty {
                return .attributed(paragraphs)
            }
            if let text = transcript.text, !text.isEmpty {
                return .plain(text)
            }
            return .empty
        }
    }

    /// #194: the texts a search cursor is built over, one per paragraph `transcriptSection`
    /// renders for `display` — the paragraph branch's texts, the single text, or none. Pure.
    /// Read off the display, not the transcript, so the cursor can never hold a different
    /// number of paragraphs than the screen draws.
    static func searchParagraphTexts(_ display: TranscriptDisplay) -> [String] {
        switch display {
        case .attributed(let paragraphs): return paragraphs.map(\.text)
        case .plain(let text): return [text]
        case .absent, .unreadable, .empty: return []
        }
    }

    /// An entry with no audio and no words: a Write button that opens the editor, the
    /// same state the toolbar pencil sets. A trashed entry gets no Write button.
    private var writeInviteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No words yet.")
                .font(TypeRole.body.font)
                .foregroundStyle(InkTone.ink.color)
                .accessibilityIdentifier("detail.writeInvite.text")
            if !readOnly {
                Button { showingEditor = true } label: {
                    Text("Write").font(TypeRole.body.font)
                }
                .accessibilityIdentifier("detail.writeInvite.button")
            }
        }
    }

    /// Absent / unreadable / present-but-empty are three distinct, calm answers — issue
    /// #11's rule, one layer up from the log reader that first drew this line. A short
    /// tail is a fourth: the text is real and there may simply be less of it than was
    /// spoken, which the library row already marks and this screen used not to.
    ///
    /// Voice-attributed paragraphs (T7 plan step 3, restyled per owner ask 2026-08-08;
    /// labels made per-journal and opt-in, issue #56 — see
    /// `VoiceDisplay`): a voice label is prefixed inline to the prose, one line, only
    /// when the entry's journal has configured a non-empty label for that voice
    /// (`VoiceDisplay.label`) — the DEFAULT render has no prefix at all. The main voice's
    /// paragraphs render in italic regardless (`VoiceDisplay.isItalic`) as a stand-in for
    /// the print-vs-cursive distinction his physical journals use — no per-voice typeface
    /// yet. **`hasApproximateBoundary` affordance (T7 Task 9.3):** a paragraph adjacent
    /// to an approximate cut gets a small, subtle trailing mark — a hint, not an error
    /// state; the split itself is never wrong, only its exact position within a word-gap
    /// is uncertain. The mark sits BESIDE the paragraph's selectable text, not inside it
    /// (Gate B Minor 2), so copying the prose never picks up an asterisk nobody typed and
    /// VoiceOver gets a labelled element instead of a bare "star". Reads whatever
    /// `TranscriptAttribution` already computed; nothing here re-derives marker/correction
    /// state.
    ///
    /// **Parked (T7 Task 9.2, ruled — Q12): cross-paragraph text selection.**
    /// `.textSelection(.enabled)` is per-`Text`, one call per paragraph below, so a drag
    /// that starts in one paragraph and ends in another selects nothing past the first
    /// paragraph's boundary — a real regression against the old single flattened
    /// `Text(text)` (still visible in the `.plain` case above, where selection spans the
    /// whole transcript). Per-paragraph rendering is what makes voice labels and italics
    /// possible per paragraph in the first place, and SwiftUI's `Text` has no API for
    /// "select across these siblings" short of a custom text view. Explicitly not fixed
    /// in T7 — noted here so the next reader finds a documented trade, not a bug to
    /// rediscover.
    private var transcriptSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch Self.transcriptDisplay(transcript) {
            case .absent where Self.writeInviteVisible(hasAudio: item.hasAudio),
                 .empty where Self.writeInviteVisible(hasAudio: item.hasAudio):
                writeInviteSection
            case .absent:
                Text("This entry was not transcribed.")
                    .foregroundStyle(InkTone.inkSecondary.color)
                    .accessibilityIdentifier("detail.transcript.absent")
            case .unreadable:
                Text("The transcript could not be read.")
                    .foregroundStyle(InkTone.inkSecondary.color)
                    .accessibilityIdentifier("detail.transcript.unreadable")
            case .empty:
                Text("No speech was transcribed.")
                    .foregroundStyle(InkTone.inkSecondary.color)
                    .accessibilityIdentifier("detail.transcript.empty")
            case .plain(let text):
                (highlightedProse(text, paragraph: 0).map { Text($0) } ?? Text(text))
                    .font(TypeRole.reading.font)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("detail.transcript.text")
                    .id(Self.paragraphScrollID(0))
            case .attributed(let paragraphs):
                // Read once per render, not per paragraph: labels are a property of the
                // entry's journal, not of any one paragraph. Unfiled/dangling ->
                // defaults (no labels), same as everywhere else `item.journal` is
                // optional.
                let voiceLabels = item.journal?.voiceLabels ?? [:]
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { index, paragraph in
                        // The base identifier is unchanged for the common (non-approximate)
                        // case — nothing that already greps for
                        // "detail.transcript.paragraph.<i>" breaks. The suffix is additive,
                        // giving a future UI test something concrete to assert on without a
                        // snapshot harness.
                        // Gate B Minor 2: the approximate-boundary mark is a SIBLING of the
                        // selectable text, never concatenated into it. Concatenated, copying
                        // a paragraph yielded "…prose *" — a character the owner never wrote,
                        // pasted into wherever he was quoting himself — and VoiceOver read a
                        // bare "star" after the prose with nothing to say what it meant. As a
                        // sibling the text copies clean and the mark carries its own label.
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            // Issue #56: VoiceOver must not lose the voice
                            // distinction just because visual labels are off — the
                            // common case now that labels are opt-in. Applied only when
                            // a voice is actually in force; an unattributed paragraph
                            // keeps its default accessibility text (its own prose).
                            //
                            // Task 6 review Important 2: this used to be `.accessibility
                            // Label` on the inner `Text` conditionally, inside a `Group`
                            // with no element boundary of its own. With exactly one
                            // paragraph — the common case before voices are set, and
                            // whenever a paragraph merges into its neighbour's voice —
                            // iOS's accessibility tree flattened the whole `Group` (and
                            // its explicit label) into the OUTER `detail.transcript.text`
                            // `VStack`, exposing an auto-derived label from the raw
                            // prose instead: VoiceOver lost the voice distinction on
                            // exactly the entries this comment promises it must not.
                            // Fixed two ways together: `.accessibilityElement(children:
                            // .combine)` forces this `Group` to be its own
                            // independently-exposed element regardless of sibling count
                            // (paired with `.contain` on the outer `VStack`, below, so it
                            // stops treating a single child as mergeable into itself);
                            // and the label is now set directly on the `Group` itself,
                            // unconditionally, rather than conditionally on the inner
                            // `Text` — `.combine`'s own label-concatenation heuristic
                            // was observed (via a UI test) to derive its label from the
                            // `Text`'s literal content rather than an explicit override
                            // set on a descendant, so the override has to sit on the
                            // element boundary itself to reliably survive.
                            Group {
                                attributedParagraph(paragraph, voiceLabels: voiceLabels,
                                                    highlighted: highlightedProse(paragraph.text,
                                                                                  paragraph: index))
                            }
                                .font(TypeRole.reading.font)
                                .textSelection(.enabled)
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(paragraph.voice.map {
                                    "\(VoiceDisplay.accessibilityName(forVoice: $0, voiceLabels: voiceLabels)): \(paragraph.text)"
                                } ?? paragraph.text)
                                .accessibilityIdentifier(paragraph.hasApproximateBoundary
                                    ? "detail.transcript.paragraph.\(index).approximate"
                                    : "detail.transcript.paragraph.\(index)")
                            if paragraph.hasApproximateBoundary {
                                Text("*")
                                    .font(TypeRole.meta.font)
                                    .foregroundStyle(InkTone.inkDisabled.color)
                                    .accessibilityLabel("approximate boundary")
                                    .accessibilityIdentifier(
                                        "detail.transcript.paragraph.\(index).approximateMark")
                            }
                        }
                        .id(Self.paragraphScrollID(index))
                    }
                }
                // Task 6 review Important 2, continued: `.accessibilityElement(children:
                // .combine)` on each paragraph's `Group` (above) makes THAT view its own
                // element, but with only one paragraph this outer `VStack` still had
                // exactly one accessibility-bearing child and no boundary of its own —
                // iOS kept flattening past the `Group`'s boundary and exposing this
                // `VStack`'s identifier/auto-label instead. `.contain` tells the system
                // this view is a CONTAINER of its children's own elements, never a
                // candidate to be merged down into one itself, regardless of how many
                // paragraphs there are.
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("detail.transcript.text")
            }

            // Task 6 (#55): edit / revision-history all moved to the `⋯`
            // info sheet (`EntryInfoSheet`) — the detail screen stays the reader, the
            // transcript above is never editable in place, and no in-body button is
            // left here for any of the three.
            if transcript.isTruncated {
                Text("The end of this transcript is missing — the app closed before it "
                     + "finished writing. The recording itself is complete.")
                    .font(TypeRole.label.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
                    .accessibilityIdentifier("detail.transcript.truncated")
            }
        }
    }

    /// Builds one paragraph's `Text`: an inline, bold-secondary voice-label prefix
    /// concatenated onto the prose — SwiftUI `Text` concatenation is the only way to mix
    /// styling within one line — then italicized as a whole when
    /// `VoiceDisplay.isItalic(voice:)` says so. The prefix appears ONLY when
    /// `VoiceDisplay.label` finds a non-nil, non-empty configured label for the
    /// paragraph's voice in `voiceLabels` (issue #56, owner ruling: the
    /// default render has no label at all — voices are told apart by italic vs regular
    /// until the owner opts a journal into labels). Unattributed paragraphs
    /// (`voice == nil`) never get a prefix.
    ///
    /// **`hasApproximateBoundary` is NOT rendered here (Gate B Minor 2).** The small
    /// asterisk used to be concatenated onto the end of this `Text`, which put a character
    /// the owner never wrote inside the SELECTABLE run — copying a paragraph yielded
    /// "…prose *" — and gave VoiceOver a bare "star" to read. It now lives beside this text
    /// as a sibling in the call site's `HStack`, with its own accessibility label, so this
    /// function returns exactly the owner's words. Still consumed exactly as
    /// `TranscriptAttribution` computed it (raw taps, snapping and Task 6's marker
    /// corrections are folded in upstream — see `EntryTranscript.snappedMarkers`); nothing
    /// here re-derives marker/correction state.
    ///
    /// `Text` concatenation keeps each segment's own explicit modifiers
    /// (font/color/italic) regardless of the outer `.font(.system(.body, design:
    /// .serif))` the call site applies, which is the mechanism the voice label relies on.
    /// Delegates to `VoiceAttributedText`, which the capture screen's post-stop receipt
    /// also renders through — one implementation of what a voice mark looks like, so the
    /// receipt and the entry it opens into can never disagree about who said what.
    private func attributedParagraph(_ paragraph: TranscriptAttribution.Paragraph,
                                     voiceLabels: [String: String],
                                     highlighted: AttributedString?) -> Text {
        VoiceAttributedText.paragraph(paragraph, voiceLabels: voiceLabels, highlighted: highlighted)
    }

    /// Stop playback, then await the write and pop only on success. This used to pop
    /// **before** the write, on the theory that `ContentView`'s destination renders this
    /// screen only while `library.item(captureID)` resolves and the rescan inside
    /// `trashEntry` republishes the lists — so waiting would briefly show a view of an
    /// entry no longer in the list it was pushed from. That concern doesn't apply here:
    /// with await-then-dismiss the entry is only delisted *after* `trashEntry` succeeds,
    /// so the screen is never showing a stale, already-gone entry. Pop-first also made
    /// the failure invisible on device — the screen was gone before the caller could
    /// know the write never took, which is the bug this function now exists to not have.
    private func moveToTrash() {
        playback?.stop()
        Task {
            if await model.trashEntry(captureID) {
                dismiss()
            } else {
                trashFailed = true
            }
        }
    }
}

/// One thumbnail in `EntryDetailView`'s images strip — the generated `images/
/// thumbnails/<imageID>.jpg` preview (image capture plan Task 2), never the original.
/// A missing/corrupt thumbnail degrades to a generic placeholder icon (design doc,
/// "Thumbnails": "degrades to a generic image placeholder") rather than blocking or
/// erroring the whole strip — regeneration of a missing thumbnail is not this task's
/// concern. Reads through `LibraryScreenModel.thumbnailData(captureID:imageID:)`
/// (Task 6 fix round 1) rather than touching disk itself — see `AsyncCaptureImage`'s
/// doc comment.
private struct ImageThumbnailView: View {
    let model: LibraryScreenModel
    let captureID: String
    let sidecar: ImageSidecar

    var body: some View {
        AsyncCaptureImage(id: sidecar.id, load: {
            await model.thumbnailData(captureID: captureID, imageID: sidecar.id)
        }, loaded: { image in
            image
                .resizable()
                .scaledToFill()
        }, placeholder: {
            Image(systemName: "photo")
                .foregroundStyle(InkTone.inkSecondary.color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary)
        })
    }
}
