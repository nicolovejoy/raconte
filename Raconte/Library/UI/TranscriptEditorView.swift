import SwiftUI

/// The transcript editor, v1 (T7 Task 4). A thin binding over `TranscriptEditorModel` — the
/// `EntryDetailView.transcriptDisplay` precedent: every rule lives in the model, where
/// `RaconteTests` can reach it, and this file only draws.
///
/// **One plain text view** (T7 plan ruling Q2). Paragraphs and voices are in the text itself:
/// a blank line between paragraphs and an `LN:` or `BN:` tag where the voice changes
/// (`TextStructure`), explained by the one help line above the text. No per-paragraph views.
///
/// **No Cancel** (ruling Q1). Design §2.5 has no discard, so a Cancel that actually meant
/// Done would be a lie; navigating away IS Done. The undo story is revision history + revert
/// (Task 8), which is what the footer points at.
///
/// A full-screen push rather than a sheet (ruling Q9, keyboard-first on iPad/Mac): ⌘S
/// flushes, ⌘Return and Esc finish. Find is the system find bar (`.findNavigator`), opened by
/// the toolbar's Find button and ⌘F; its replace is an ordinary edit and reaches the model
/// through `onChange(of: model.text)`. No word count, and no editor-owned undo stack in v1 —
/// the system text view's own undo is whatever it is.
struct TranscriptEditorView: View {
    @Bindable var model: TranscriptEditorModel
    let library: LibraryScreenModel
    let captureID: String
    /// The entry, shared with the screen underneath, for the journal and date strip. A
    /// binding and not a callback into that screen: a closure that captures the entry screen,
    /// handed to this pushed view, makes SwiftUI on the Mac re-run both screens without end
    /// (build 42 hung on the pencil).
    @Binding var item: EntryListItem
    /// The entry's photos, shown beside the text when there is room (`EditorPhotoRule`).
    let images: [ImageSidecar]
    /// Where the photos are scrolled to, shared with the entry screen underneath.
    @Binding var photoPlace: PhotoColumnPlace?
    /// True for an entry New Entry just made: closing the editor with nothing in the entry
    /// deletes it. A plain value from the entry screen, never a callback into it.
    let discardsIfUntouched: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var textFocused: Bool

    /// `done()` refused. The screen stays, and says why.
    @State private var saveFailed = false

    /// The system find bar over the text view.
    @State private var findShown = false

    /// The journal picker and backdate sheet, this screen's own: the entry screen beneath
    /// owns another, and the two never ask for a sheet at once.
    @State private var metadata = EntryMetadataPresenter()

    /// The editing area's own width: a window or iPad split can be narrow on a wide device.
    @State private var editingWidth: CGFloat = 0

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("editor.loading")
            case .readOnly(let editability):
                readOnlyBody(editability)
            case .editing, .failed:
                editingBody
            }
        }
        .navigationTitle(EntryAction.edit.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { finish() }
                    .keyboardShortcut(.defaultAction)      // ⌘Return
                    .accessibilityIdentifier("editor.done")
            }
        }
        .background {
            // Keyboard-only affordances (ruling Q9). Invisible rather than `.hidden()`:
            // a hidden view is removed from the hierarchy and its shortcut goes with it.
            VStack {
                Button("Save now") { Task { await model.flush() } }
                    .keyboardShortcut("s", modifiers: .command)
                Button("Finish") { finish() }
                    .keyboardShortcut(.cancelAction)       // Esc
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
        .task { await model.open() }
        // Ruling Q1: navigating away IS Done. This screen is a `navigationDestination` push,
        // so system Back and interactive swipe-back are always available and neither routes
        // through the Done button. Without this, popping inside the 2 s debounce window
        // dropped the last keystrokes entirely — the armed window holds `[weak self]` and the
        // model's only strong reference is the detail screen's `@State`. `finishIfNeeded()`
        // is idempotent, so the `dismiss()` in `finish()` landing here next is a no-op.
        .onDisappear {
            // The Bool is not dropped on the floor here (Gate A Critical 1): whichever exit
            // path discovers a refusal records it on the MODEL, and `EntryDetailView` — the
            // screen still alive to show an alert — reports it. This view is being removed;
            // it has nowhere to render a failure itself, which is precisely why the model
            // owns `unreportedSaveFailure` rather than this call owning the answer.
            //
            // A sidebar click pops this screen and the entry screen together, and the entry
            // screen's close handler may then never run, so the untouched-entry discard is
            // asked for here too, after a save that went through.
            Task {
                let saved = await model.finishIfNeeded()
                if saved && discardsIfUntouched {
                    await library.discardUntouchedEntry(captureID)
                }
            }
        }
        // Leaving `.active` is one of the three flush triggers (§12.1), alongside the
        // debounce firing and Done. It is a flush, never a close: only `done()` and the
        // store's own stale/hour rules may close a draft.
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            Task { await model.flush() }
        }
        .alert("Couldn’t save this edit", isPresented: $saveFailed) {
            Button("OK") { saveFailed = false }
        } message: {
            Text("Your words are still here on screen. Try Done again.")
        }
        .modifier(EntryMetadataSheets(presenter: metadata, model: library,
                                      item: item, idPrefix: "editor", onChanged: refreshItem))
    }

    /// After a journal or date change: adopts the library's copy of the entry and nothing
    /// else. Not the entry screen's `refresh()`, which runs `recoverStaleDraftBeforeRead` and
    /// so closes a draft left idle past the session limit — the draft this screen is open
    /// on. The entry screen runs its full `refresh()` once this one pops.
    private func refreshItem() async {
        if let latest = library.item(captureID) { item = latest }
    }

    // MARK: - Journal and date

    /// Journal and date, editable whatever the transcript's state. Each change is written
    /// when it is made (`EntryMetadataSheets`), so a pop loses nothing.
    private var metadataStrip: some View {
        HStack(spacing: 20) {
            stripButton(item.journal?.name ?? "Unfiled", systemImage: "book.closed",
                        identifier: "editor.journal") { metadata.openJournalPicker() }
            stripButton(EntryDetailView.navigationTitleText(for: item), systemImage: "calendar",
                        identifier: "editor.date") { metadata.openBackdate(for: item) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stripButton(_ title: String, systemImage: String, identifier: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(TypeRole.label.font)
        .foregroundStyle(InkTone.inkSecondary.color)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Editing

    private var showsPhotos: Bool {
        EditorPhotoRule.showsPhotos(editorWidth: editingWidth, photoCount: images.count,
                                    isPhone: EditorPhotoRule.isPhone)
    }

    /// The stack is always here and only the photos come and go, so the text view keeps its
    /// identity — cursor, undo and focus — when a resize crosses the limit. An `if/else`
    /// around two layouts would rebuild it.
    private var editingBody: some View {
        HStack(spacing: 0) {
            if showsPhotos {
                EditorPhotoColumn(library: library, captureID: captureID, images: images,
                                  place: $photoPlace)
                    .frame(maxWidth: .infinity)
            }
            textColumn
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { editingWidth = $0 }
        // Here rather than in `body`'s toolbar, so Find is up exactly while the text is.
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { findShown.toggle() } label: {
                    Label("Find", systemImage: "magnifyingglass")
                }
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityIdentifier("editor.find")
            }
        }
    }

    private var textColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            metadataStrip

            if model.resumedFromDraft {
                notice("Picking up where you left off — this is your unsaved edit, "
                       + "not the recording’s transcript.")
                    .accessibilityIdentifier("editor.resumedNotice")
            }

            if model.draftClosedBeneathSession {
                notice("This edit was saved as a revision while you were away. "
                       + "Anything you type now continues from there.")
                    .accessibilityIdentifier("editor.recoveredNotice")
            }

            if case .failed(let reason) = model.state {
                notice("The last save didn’t take: \(reason)")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("editor.saveError")
            }

            // Only a structured session reads tags; elsewhere a typed `LN:` is literal text.
            if model.isStructuredSession {
                notice(TranscriptEditorModel.structureHelp)
                    .accessibilityIdentifier("editor.structureHelp")
            }

            TextEditor(text: $model.text)
                .font(TypeRole.reading.font)
                .findNavigator(isPresented: $findShown)
                .focused($textFocused)
                .defaultFocus($textFocused, true)
                // The text view does not exist while the model loads, so `defaultFocus`
                // alone has nothing to land on; ask again once editing begins. Not on a
                // recovery from a failed save: the text view never went away, and the
                // owner may be typing in the Find bar.
                .onChange(of: model.state, initial: true) { old, state in
                    if case .failed = old { return }
                    if state == .editing { textFocused = true }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("editor.text")
                .onChange(of: model.text) { _, _ in model.textChanged() }
                .overlay(alignment: .topLeading) {
                    if TranscriptEditorModel.showsStartPrompt(text: model.text) {
                        Text(TranscriptEditorModel.startPrompt)
                            .font(TypeRole.reading.font)
                            .foregroundStyle(InkTone.inkSecondary.color)
                            .padding(.leading, Self.startPromptLeading)
                            .padding(.top, Self.startPromptTop)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("editor.startPrompt")
                    }
                }

            Text("Every version is kept. Earlier ones stay in this entry’s history.")
                .font(TypeRole.label.font)
                .foregroundStyle(InkTone.inkSecondary.color)
                .accessibilityIdentifier("editor.historyNote")
        }
        .padding(16)
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Start prompt

    /// Where the text view puts its first typed character, so the prompt's first glyph
    /// lands on it. The text views' own insets differ: UIKit pads the top by its 8 pt
    /// container inset, AppKit's text view starts at the top edge; both pad the leading
    /// edge by the 5 pt line-fragment padding.
    #if os(iOS)
    private static let startPromptLeading: CGFloat = 5
    private static let startPromptTop: CGFloat = 8
    #else
    private static let startPromptLeading: CGFloat = 5
    private static let startPromptTop: CGFloat = 0
    #endif

    // MARK: - Read-only

    /// Sentences, not a disabled text box. A degraded chain additionally offers the
    /// `live.jsonl` text — labeled as the un-edited machine transcript, never as "the
    /// transcript" (ruling Q5).
    private func readOnlyBody(_ editability: EntryChainSnapshot.Editability) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                metadataStrip

                Text(TranscriptEditorModel.readOnlySentence(editability))
                    .accessibilityIdentifier("editor.readOnlyReason")

                // The owner's own unsaved words, kept across a refused re-entry (re-review
                // Important). Readable and selectable so they can be copied somewhere safe —
                // the refusal is about SAVING, not about showing someone their own writing.
                if model.hasUnsavedChanges, !model.text.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Your unsaved edit")
                            .font(TypeRole.headline.font)
                        Text(model.text)
                            .font(TypeRole.reading.font)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("editor.unsavedText")
                        Text("This can’t be saved while the entry is in this state. Copy it "
                             + "somewhere safe if you need it — it will be lost when you "
                             + "leave this entry.")
                            .font(TypeRole.label.font)
                            .foregroundStyle(InkTone.inkSecondary.color)
                    }
                }

                if let machineTranscript = model.machineTranscript {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("The un-edited machine transcript")
                            .font(TypeRole.headline.font)
                        Text(machineTranscript)
                            .font(TypeRole.reading.font)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("editor.machineTranscript")
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func notice(_ message: String) -> some View {
        Text(message)
            .font(TypeRole.label.font)
            .foregroundStyle(InkTone.inkSecondary.color)
    }

    // MARK: - Finish

    /// Await the write, then dismiss — never the reverse. The 2026-08-03 detail-trash bug
    /// was exactly a pop-first-write-later, which made the failure invisible on device.
    private func finish() {
        Task {
            if await model.finishIfNeeded() {
                dismiss()
            } else {
                saveFailed = true
            }
        }
    }
}
