import SwiftUI
import UniformTypeIdentifiers

/// Where a `LibraryView` push lands (also entry detail, since both screens share one
/// `LibraryScreenModel`). Lives here rather than in `ContentView` because the library
/// screen is what mints the value `NavigationLink`s push.
///
/// `.trash` retired (nav T5): Trash is now its own sidebar place (`Place.trash`), reached
/// directly rather than as a push nested under the library screen.
enum LibraryDestination: Hashable {
    /// `highlight` is set only by a Search result: the terms the entry's detail view marks.
    /// `start` is `.reading` everywhere except New Entry (`EntryStart`).
    case entry(String, highlight: SearchHighlight? = nil, start: EntryStart = .reading)
    /// The journal editor (Task 6), pushed from `LibraryCoverBand.onEdit`. Journal id.
    case journalEditor(String)
}

/// The library screen (M3 T4, phone mockup; nav T5 dropped the journal filter chips and
/// the Trash link — both are sidebar places now): entries grouped by year of
/// `effectiveDate` descending, one quiet row each. Trashed entries are never shown here, except a swiped row that lingers for its undo window (#83).
struct LibraryView: View {
    let model: LibraryScreenModel
    /// From the PLACE that routed here (`ContentView.libraryTitle`) — "All Entries" for
    /// the cross-journal scope, a journal's own name for a scoped one.
    let title: String
    /// The journal itself, when this place is a single journal — `nil` for All Entries,
    /// which is not a journal and shows no header (spec ruling 5).
    let journal: Journal?
    /// Pushes `.journalEditor(id)` onto `router.detailPath` (wired in `ContentView`).
    /// A no-op default keeps `#Preview`/tests that never tap the header working.
    var onEditJournal: (String) -> Void = { _ in }
    /// Pushes `.entry(captureID, start:)` onto `router.detailPath` for a freshly minted
    /// blank entry (the New Entry toolbar menu's Write and Photo), with how its
    /// screen begins — same no-op-default-for-previews shape as `onEditJournal` above.
    var onCreateEntry: (String, EntryStart) -> Void = { _, _ in }
    /// The floating record button (Task 11, #117): selects this journal as current and
    /// routes to capture. Wired in `ContentView` — for a scoped journal, selects it via
    /// `CaptureScreenModel.selectJournal` first; for All Entries (not a journal), records
    /// into whatever journal is already current. Same no-op-default-for-previews shape as
    /// `onEditJournal`/`onCreateEntry` above.
    var onRecord: () -> Void = {}
    /// What Esc does on this list: `ContentView` passes it only while the list is the screen
    /// on top, so nil means Esc is not this screen's to take.
    var onEscape: (() -> Void)? = nil

    /// What the journal picker is moving, for a row's Move and the Select bar's alike.
    /// Held here rather than per-row `@State` because one sheet serves every row. Trash has
    /// no pending state: a swipe trashes at once and lingers (#83).
    @State private var moveRequest: LibraryMoveRequest?
    /// The journal picked in the sheet, held until it has gone: a move that fails raises an
    /// alert, and an alert raised over a sheet that is still up can be lost.
    @State private var pendingMove: PendingMove?
    /// Set by the picker's New Journal row while the sheet is still up; the sheet's
    /// `onDismiss` turns it into the prompt.
    @State private var pendingNewJournalPrompt = false
    @State private var showingNewJournalPrompt = false
    @State private var draftJournalName = ""
    /// What the New Journal prompt will move. `moveRequest` is nil once the sheet has gone.
    @State private var newJournalRequest: LibraryMoveRequest?
    @State private var createJournalFailed = false

    private struct PendingMove {
        var request: LibraryMoveRequest
        var journalID: String
    }

    /// Any of this list's sheets, alerts or dialogs is up, or a picked journal or the New
    /// Journal prompt is waiting for the picker to go. On iPad a sheet shares the window, so
    /// Esc must not reach the list underneath.
    private var isPresenting: Bool {
        let choosingJournal = moveRequest != nil || pendingMove != nil || pendingNewJournalPrompt
            || showingNewJournalPrompt || createJournalFailed
        let alerting = moveFailed || trashFailed || createEntryFailed || bulkFailure != nil
        return choosingJournal || alerting || confirmingBulkTrash
    }

    /// Select mode (#128). On the VIEW, deliberately — the inverse of the
    /// capture-screen lifetime invariant: selection *should* die on navigation away.
    /// Flat set of capture ids, so it spans the year/month grouping for free.
    @State private var selection = BulkSelection()
    /// Bulk trash confirms because a seven-entry action is not a one-entry action (a
    /// single-row swipe lingers with undo instead, #83). Move needs no confirmation of its
    /// own: picking the journal is one.
    @State private var confirmingBulkTrash = false
    /// A completed bulk operation with a nonzero `failed` — presented with BOTH counts,
    /// never swallowed. The failed ids are re-selected by then (see `finishBulkAction`).
    @State private var bulkFailure: BulkFailureReport?

    /// What the partial-failure alert needs to say: which action, and both counts.
    private struct BulkFailureReport {
        var title: String
        var succeeded: Int
        var failed: Int
    }

    /// Sidecar writes that reported failure — same swallowed-`try?` family as
    /// `EntryDetailView`/`TrashView`.
    @State private var trashFailed = false
    @State private var moveFailed = false
    /// `BlankEntryMinter` write failure surfaced to the owner — one more instance of the
    /// `trashFailed`/`moveFailed` family (image capture plan Task 7).
    @State private var createEntryFailed = false

    var body: some View {
        // Split into `screenStack` + three dialog-group functions + `toolbarContent`
        // because one monolithic modifier chain stopped type-checking in reasonable
        // time once the select-mode chrome (#128) joined it.
        withBulkDialogs(withMovePicker(withSingleEntryDialogs(screenStack)))
            // In Select mode Esc leaves the mode first, as its Done button does.
            .onEscape(enabled: onEscape != nil && !isPresenting) {
                if selection.isActive {
                    selection = BulkSelection()
                } else {
                    onEscape?()
                }
            }
            .sensoryFeedback(.success, trigger: model.trashCompletions)
            .navigationTitle(title)
            .toolbar { toolbarContent }
            .task { await model.rescan() }
    }

    private var screenStack: some View {
        VStack(spacing: 0) {
            if model.journalsUnreadable { registryBanner }
            // Above `content`, not inside the List's non-empty branch: a freshly
            // created journal has zero entries and would otherwise show `emptyState`
            // with no header at all — an owner-created journal with nothing recorded
            // yet must still be reachable for editing (spec ruling 5 doesn't carve out
            // an exception for an empty one). Full-bleed (no horizontal padding): the
            // cover band spans edge to edge per spec.
            journalHeader
            content
            #if DEBUG
            skippedNote
            sweepNote
            #endif
        }
        .background(InkTone.paper.color)
        .overlay(alignment: .bottomTrailing) {
            // Hidden in select mode: the selection bar owns the bottom edge, and a
            // record button floating over "n selected · Move · Trash" would sit on
            // top of the very controls the mode exists for.
            if !selection.isActive { floatingRecordButton }
        }
        .safeAreaInset(edge: .bottom) {
            if selection.isActive { selectionBar }
        }
    }

    /// The toolbar, extracted (with the three dialog modifier groups below) because one
    /// monolithic `body` expression stopped type-checking in reasonable time once the
    /// select-mode chrome joined it.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if selection.isActive {
            ToolbarItem {
                Button("Done") {
                    // Leaving the mode clears the selection — nothing about it
                    // survives the mode, let alone the view.
                    selection = BulkSelection()
                }
                .accessibilityIdentifier("library.selectDone")
            }
        } else {
            ToolbarItem {
                Button("Select") { selection.isActive = true }
                    .disabled(model.items.isEmpty)
                    .accessibilityIdentifier("library.select")
            }
            ToolbarItem {
                // An SF Symbol only in this label: a macOS `Menu` label paints any other
                // image at its intrinsic size.
                Menu {
                    Button { createEntry(.writing) } label: {
                        Label("Write", systemImage: "square.and.pencil")
                    }
                    .accessibilityIdentifier("library.newEntry.write")
                    Button { createEntry(.addingPhoto) } label: {
                        Label("Photo", systemImage: "photo")
                    }
                    .accessibilityIdentifier("library.newEntry.photo")
                } label: {
                    Label("New Entry", systemImage: "plus")
                }
                .accessibilityIdentifier("library.newEntry")
            }
        }
    }

    /// Makes a blank entry in this journal and opens it with `start`.
    private func createEntry(_ start: EntryStart) {
        Task {
            if let captureID = await model.createBlankEntry(journalID: journal?.id) {
                onCreateEntry(captureID, start)
            } else {
                createEntryFailed = true
            }
        }
    }

    /// The journal picker for a row's Move and the Select bar's, with the New Journal
    /// prompt that can follow it. Both the prompt and the move wait for the sheet to go.
    private func withMovePicker(_ base: some View) -> some View {
        base
        .sheet(item: $moveRequest, onDismiss: {
            // Both are cleared whichever one runs: a journal row and the New Journal row can
            // both be tapped while the sheet is going, and a leftover would act next time.
            let move = pendingMove
            let wantsNewJournal = pendingNewJournalPrompt
            pendingMove = nil
            pendingNewJournalPrompt = false
            if let move {
                newJournalRequest = nil
                Task { await perform(move.request, toJournal: move.journalID) }
            } else if wantsNewJournal {
                draftJournalName = ""
                showingNewJournalPrompt = true
            }
        }) { request in
            JournalPickerSheet(
                journals: model.journals,
                covers: model.journalCovers,
                currentJournalID: request.currentJournalID,
                title: request.pickerTitle,
                dateLine: { model.dateLine(forJournal: $0) },
                entryCount: { model.entryCount(forJournal: $0) },
                onSelect: { journalID in
                    guard journalID != request.currentJournalID else { return }
                    pendingMove = PendingMove(request: request, journalID: journalID)
                },
                onNewJournal: {
                    newJournalRequest = request
                    pendingNewJournalPrompt = true
                })
        }
        .newJournalPrompt(isPresented: $showingNewJournalPrompt, name: $draftJournalName,
                          idPrefix: "library", onCancel: { newJournalRequest = nil }) { name in
            guard let request = newJournalRequest else { return }
            newJournalRequest = nil
            Task { await createJournal(named: name, andMove: request) }
        }
        .alert("Couldn’t create the journal", isPresented: $createJournalFailed) {
            Button("OK") { createJournalFailed = false }
        } message: {
            Text("The journal didn’t save. Try again.")
        }
    }

    private func requestMove(_ captureIDs: [String]) {
        moveRequest = LibraryMoveRequest(captureIDs: captureIDs, items: model.items)
    }

    private func perform(_ request: LibraryMoveRequest, toJournal journalID: String) async {
        if request.isBulk {
            finishBulkAction(await model.bulkMove(request.captureIDs, toJournal: journalID),
                             failureTitle: "Some entries couldn’t be moved")
        } else if await model.moveEntry(request.captureIDs[0], toJournal: journalID) {
            // One entry can also come from the Select bar, which a finished move leaves.
            if selection.isActive { selection = BulkSelection() }
        } else {
            moveFailed = true
        }
    }

    /// A journal that didn't save moves nothing. The rescan comes before the move so the
    /// list knows the new journal first.
    private func createJournal(named name: String, andMove request: LibraryMoveRequest) async {
        let created: Journal
        do {
            created = try await model.journalStore.create(name: name)
        } catch JournalError.emptyName {
            return      // Create is disabled for a blank name.
        } catch {
            createJournalFailed = true
            return
        }
        await model.rescan()
        await perform(request, toJournal: created.id)
    }

    /// The per-row alerts, out of `body` (see the type-checking note there). Attached above
    /// the screen's whole stack, per the repo rule that a dialog on a nested child can
    /// silently never present.
    private func withSingleEntryDialogs(_ base: some View) -> some View {
        base
        .alert(EntryAction.trashFailedOne, isPresented: $trashFailed) {
            Button("OK") { trashFailed = false }
        } message: {
            Text("The change didn’t save. Try again.")
        }
        .alert("Couldn’t move this entry", isPresented: $moveFailed) {
            Button("OK") { moveFailed = false }
        } message: {
            Text("The change didn’t save. Try again.")
        }
        .alert("Couldn’t create a new entry", isPresented: $createEntryFailed) {
            Button("OK") { createEntryFailed = false }
        } message: {
            Text("The change didn’t save. Try again.")
        }
    }

    /// #128 bulk trash confirmation and the partial-failure alert — same outer-view
    /// attachment rule as `withSingleEntryDialogs`. The count in the title is the
    /// whole point: it is what makes a mis-selection visible before it lands.
    private func withBulkDialogs(_ base: some View) -> some View {
        base
        .confirmationDialog(EntryAction.trashConfirmation(count: selection.count),
                            isPresented: $confirmingBulkTrash,
                            titleVisibility: .visible) {
            Button(EntryAction.moveToTrash.title, role: .destructive) {
                confirmingBulkTrash = false
                let ids = selection.sortedIDs
                Task {
                    finishBulkAction(await model.bulkTrash(ids),
                                     failureTitle: EntryAction.trashFailedSome)
                }
            }
            .accessibilityIdentifier("library.confirmBulkTrash")
            Button("Cancel", role: .cancel) { confirmingBulkTrash = false }
        } message: {
            Text("You can restore them from the Trash for \(TrashPolicy.retentionDays) days.")
        }
        .alert(bulkFailure?.title ?? "", isPresented: Binding(
            get: { bulkFailure != nil },
            set: { if !$0 { bulkFailure = nil } })
        ) {
            Button("OK") { bulkFailure = nil }
        } message: {
            let succeeded = bulkFailure?.succeeded ?? 0
            let failed = bulkFailure?.failed ?? 0
            Text("\(succeeded) succeeded, \(failed) failed. "
                 + "The entries that failed are still selected — try again.")
        }
    }

    // MARK: - Select mode (#128)

    /// The shared epilogue of both bulk operations: full success leaves select mode;
    /// partial failure stays in it with EXACTLY the failed ids re-selected — so the
    /// owner can retry or investigate precisely those — and reports both counts.
    /// A bulk operation must never read as plain success when some entries did not move.
    private func finishBulkAction(_ result: LibraryScreenModel.BulkResult, failureTitle: String) {
        if result.failed.isEmpty {
            selection = BulkSelection()
        } else {
            selection.clear()
            selection.selectAll(result.failed)
            bulkFailure = BulkFailureReport(title: failureTitle,
                                            succeeded: result.succeeded,
                                            failed: result.failed.count)
        }
    }

    /// The bottom action bar, present only in select mode. Explicit point sizes, not
    /// text-style names — `.callout` is 16 pt on iOS but 12 pt on macOS, and this bar
    /// renders on both platforms from this one file.
    private var selectionBar: some View {
        HStack(spacing: 16) {
            Button("Select All") { selection.selectAll(model.items.filter { !model.isLingering($0.captureID) }.map(\.captureID)) }
                .accessibilityIdentifier("library.selectAll")
            Spacer()
            Text("\(selection.count) selected")
                .font(.system(size: TypeScale.libraryRowMeta).monospacedDigit())
                .foregroundStyle(InkTone.inkSecondary.color)
                .accessibilityIdentifier("library.selectionCount")
            Spacer()
            Button(EntryAction.moveToJournal.shortTitle) { requestMove(selection.sortedIDs) }
                .disabled(selection.isEmpty)
                .accessibilityIdentifier("library.bulkMove")
            Button(EntryAction.moveToTrash.shortTitle, role: .destructive) { confirmingBulkTrash = true }
                .disabled(selection.isEmpty)
                .accessibilityIdentifier("library.bulkTrash")
        }
        .font(.system(size: TypeScale.selectionBarText))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(InkTone.paperInset.color)
    }

    /// The scan knew the registry was damaged and nothing said so. Calm and specific:
    /// the entries are all here, only their filing is unreadable.
    private var registryBanner: some View {
        Text("Your journals couldn’t be read, so entries aren’t showing which one they’re in.")
            .font(TypeRole.label.font)
            .foregroundStyle(InkTone.inkSecondary.color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .accessibilityIdentifier("library.journalsUnreadable")
    }

    /// DEBUG only — see `LibraryScreenModel.skipped` for why this is not shipping chrome.
    @ViewBuilder
    private var skippedNote: some View {
        if !model.skipped.isEmpty {
            Text("\(model.skipped.count) capture directory(s) skipped — nothing durable in them.")
                .font(TypeRole.meta.font)
                .foregroundStyle(InkTone.inkSecondary.color)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .accessibilityIdentifier("library.skippedNote")
        }
    }

    /// DEBUG only, and only for skips — see `LibraryScreenModel.lastSweep`. A permanent
    /// deletion the owner asked for thirty days ago needs no notice; a directory the
    /// sweep *keeps* declining to remove is one that will sit in the trash forever.
    @ViewBuilder
    private var sweepNote: some View {
        if let sweep = model.lastSweep, !sweep.skipped.isEmpty || !sweep.pendingRemovalFailures.isEmpty {
            let pending = sweep.pendingRemovalFailures.count
            Text("Trash sweep: \(sweep.deleted.count) erased, \(sweep.skipped.count) skipped."
                + (pending > 0 ? ", \(pending) pending" : ""))
                .font(TypeRole.meta.font)
                .foregroundStyle(InkTone.inkSecondary.color)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .accessibilityIdentifier("library.sweepNote")
        }
    }

    /// The journal itself, above its entries (spec ruling 5) — `nil` (renders nothing)
    /// for All Entries, which is not a journal. `LibraryCoverBand` (below) replaces the
    /// old `JournalHeaderCard` row (#117 — the dropped half of PR 3).
    @ViewBuilder
    private var journalHeader: some View {
        if let journal {
            LibraryCoverBand(name: journal.name,
                             cover: model.journalCovers[journal.id],
                             subtitle: JournalPickerSheet.rowSubtitle(
                                 dateLine: model.dateLine(forJournal: journal.id),
                                 entryCount: model.entryCount(forJournal: journal.id)),
                             onEdit: { onEditJournal(journal.id) })
        }
    }

    /// 60 pt, bottom-trailing, `InkTone.record.color` — starts capture into this journal
    /// (Task 11). Shown for both a scoped journal and All Entries (spec: "for the All
    /// Entries scope it records into the current journal unchanged" — the button itself
    /// doesn't disappear, only what `onRecord` does behind it differs, and that decision
    /// is made by the caller, not this view).
    private var floatingRecordButton: some View {
        Button(action: onRecord) {
            Image(systemName: "mic.fill")
                .font(.system(size: TypeScale.libraryRecordGlyph, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(InkTone.record.color, in: Circle())
                .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        }
        .buttonStyle(.plain)
        .padding(20)
        .accessibilityIdentifier("library.record")
        .accessibilityLabel("Record")
    }

    @ViewBuilder
    private var content: some View {
        if model.items.isEmpty {
            // "No recordings yet" is a claim about the disk, and a running scan has not
            // made it yet. Gated on `isLoading` so a slow first scan doesn't tell the
            // owner his library is empty and then contradict itself.
            if model.isLoading { scanningState } else { emptyState }
        } else {
            List {
                ForEach(model.yearGroups) { group in
                    Section(String(group.year)) {
                        // Month sub-headers within the year section (Task 11 spec) — a
                        // second `ForEach` nested in the same `Section`'s content, not a
                        // nested `Section`: SwiftUI's `List` does not support nesting a
                        // `Section` inside another `Section`'s content.
                        ForEach(EntryListItem.monthGroups(of: group.items)) { monthGroup in
                            // A `.year`-precision backdate's group has no month name
                            // (final-review finding 1) — no header row for it; the
                            // year `Section` header above already covers those rows.
                            if let month = monthGroup.month {
                                Text(month)
                                    .font(TypeRole.label.font.weight(.semibold))
                                    .foregroundStyle(InkTone.inkSecondary.color)
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(InkTone.paper.color)
                                    .accessibilityIdentifier("library.monthHeader")
                            }

                            ForEach(monthGroup.items) { item in
                                if model.isLingering(item.captureID) {
                                    lingeringRow(item)
                                } else if selection.isActive {
                                    // Select mode (#128): the row toggles instead of
                                    // navigating; swipe actions and the context menu
                                    // are suppressed by living only on the other
                                    // branch. The whole row is the toggle target — a
                                    // deliberate dodge of the known trap where a tap
                                    // on a control inside a List row hits the merged
                                    // label frame and silently does nothing.
                                    selectableRow(item)
                                } else {
                                    navigableRow(item)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(InkTone.paper.color)
            .accessibilityIdentifier("library.list")
            // Final-review finding 3: the floating record button (60 pt + 20 pt
            // padding) overlays the list, and a `List` can't scroll past its own
            // content — without this the last row's trailing side sits permanently
            // under the button. Clearance, not decoration.
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 84) }
        }
    }

    private func selectableRow(_ item: EntryListItem) -> some View {
        Button {
            selection.toggle(item.captureID)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selection.isSelected(item.captureID)
                        ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selection.isSelected(item.captureID)
                        ? InkTone.accent.color : InkTone.inkSecondary.color)
                LibraryEntryRow(model: model, item: item, showsJournalName: journal == nil)
            }
        }
        .buttonStyle(.plain)
        // On the Button, the row's leaf control in this mode — same flattening
        // reasoning as `library.entryLink` on the NavigationLink below. The merged
        // element's VALUE carries the selection state so a UI test can assert which
        // rows are selected without depending on the checkmark glyph.
        .accessibilityIdentifier("library.selectRow")
        .accessibilityValue(selection.isSelected(item.captureID) ? "selected" : "not selected")
        .listRowBackground(InkTone.paper.color)
    }

    /// The two-second undo window after a swipe-to-trash (#83): the entry is already in
    /// Trash; this row holds its place and a tap brings it back. A `Button`, not a
    /// `NavigationLink` — there is nothing to navigate to, and no swipe actions: a second
    /// swipe is meaningless here.
    private func lingeringRow(_ item: EntryListItem) -> some View {
        Button {
            Task { await model.undoTrash(item.captureID) }
        } label: {
            HStack {
                Label("Deleting this entry…", systemImage: EntryAction.moveToTrash.systemImage)
                Spacer()
                Text("Tap to undo")
            }
            .font(TypeRole.label.font)
            .foregroundStyle(InkTone.inkSecondary.color)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library.row.lingering")
        .listRowBackground(InkTone.paper.color)
    }

    private func navigableRow(_ item: EntryListItem) -> some View {
        NavigationLink(value: LibraryDestination.entry(item.captureID)) {
            LibraryEntryRow(model: model, item: item,
                            showsJournalName: journal == nil)
        }
        // On the LINK, not on the row inside it. A `NavigationLink`
        // merges its label's children into one accessibility element,
        // so `LibraryEntryRow`'s own `library.row` identifier is not
        // independently queryable — a UI test has to read the merged
        // label off this identifier instead (see `library.row.duration`'s
        // doc comment below for the same technique applied to duration).
        .accessibilityIdentifier("library.entryLink")
        .listRowBackground(InkTone.paper.color)
        // Trailing swipe (trash first, so a full swipe trashes —
        // platform convention) plus a Mac-convention right-click
        // context menu with the same two handlers. Trash goes through
        // `LibraryScreenModel.swipeTrash`, the lingering path (#83): the entry is
        // trashed at once and its row holds for a tap-to-undo window. The detail
        // screen keeps its confirmation (ruling 2) — no dialog here.
        .swipeActions(edge: .trailing) {
            // No `role: .destructive` (#27): that role makes SwiftUI remove the row
            // optimistically, and this row must STAY for the undo window (#83).
            Button {
                Task { if !(await model.swipeTrash(item.captureID)) { trashFailed = true } }
            } label: {
                Label(EntryAction.moveToTrash.shortTitle, systemImage: EntryAction.moveToTrash.systemImage)
            }
            .tint(.red)
            .accessibilityIdentifier("library.row.trashSwipe")

            Button {
                requestMove([item.captureID])
            } label: {
                Label(EntryAction.moveToJournal.shortTitle, systemImage: EntryAction.moveToJournal.systemImage)
            }
            .tint(.blue)
            .accessibilityIdentifier("library.row.moveSwipe")
        }
        .contextMenu {
            Button {
                requestMove([item.captureID])
            } label: {
                Label(EntryAction.moveToJournal.title, systemImage: EntryAction.moveToJournal.systemImage)
            }
            .accessibilityIdentifier("library.row.moveMenu")
            Button(role: .destructive) {
                Task { if !(await model.swipeTrash(item.captureID)) { trashFailed = true } }
            } label: {
                Label(EntryAction.moveToTrash.title, systemImage: EntryAction.moveToTrash.systemImage)
            }
            .accessibilityIdentifier("library.row.trashMenu")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("No recordings yet")
                .font(TypeRole.headline.font)
            Text("Entries you record will show up here.")
                .font(TypeRole.label.font)
                .foregroundStyle(InkTone.inkSecondary.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("library.empty")
    }

    private var scanningState: some View {
        ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("library.scanning")
    }
}

/// One library row: effective date, a serif snippet, duration, journal name, and two
/// quiet markers — backdated and degraded. Neither marker is alarming; both carry an
/// accessibility label naming exactly what they mean rather than raising an icon that
/// reads as an error.
struct LibraryEntryRow: View {
    /// Only needed for the leading thumbnail's model-mediated read
    /// (`thumbnailData(captureID:imageID:)`) — image capture plan Task 7. Every other
    /// field on this row comes from `item` alone, same as before that task.
    let model: LibraryScreenModel
    let item: EntryListItem
    /// `false` when this list is scoped to one journal — the journal is already named by
    /// `LibraryCoverBand` above, so repeating it on every row is noise (Task 11 spec:
    /// "drop the per-row journal-name caption when the list is scoped to a journal").
    /// `true` for All Entries, where the caption is the only place a row says which
    /// journal it belongs to.
    var showsJournalName: Bool = true

    /// image capture plan Task 9: row-level drag-and-drop target, design doc's "the
    /// entry list row" alongside the detail screen's own `.onDrop`
    /// (`EntryDetailView.handleImageProviders`). Cosmetic highlight only.
    @State private var imageDropTargeted = false
    /// Same failure surface as `EntryDetailView.imageAddFailed` — a dropped item that
    /// wasn't a usable image, or a write that failed — shown here because the row has
    /// no other place to report it (unlike the detail screen, a library row has no
    /// sheet to reopen).
    @State private var imageAddFailed = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            thumbnail

            rowContent
        }
        .padding(.vertical, 6)
        .accessibilityIdentifier("library.row")
        // image capture plan Task 9. Left cross-platform (not `#if os(macOS)`-gated) —
        // same reasoning as `EntryDetailView`'s own `.onDrop`: SwiftUI's `.onDrop`
        // compiles and is documented to work on iPadOS with no extra code in the common
        // case, and there is no iPad simulator in this environment to confirm it live,
        // so this is written once for both platforms rather than force-gated and then
        // untested either way.
        .onDrop(of: [.image], isTargeted: $imageDropTargeted, perform: handleImageProviders)
        .background {
            if imageDropTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .alert("Couldn’t Use That Photo", isPresented: $imageAddFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    /// Row-level counterpart to `EntryDetailView.handleImageProviders` — same
    /// `ImageDropSource.extract` data-extraction step, then the SAME
    /// `LibraryScreenModel.addImage` the detail screen's picker sheet and drop/paste all
    /// terminate at.
    private func handleImageProviders(_ providers: [NSItemProvider]) -> Bool {
        guard providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) else {
            return false
        }
        let captureID = item.captureID
        Task {
            guard let (data, type) = await ImageDropSource.extract(from: providers) else {
                imageAddFailed = true
                return
            }
            if !(await model.addImage(captureID, data: data, sourceUTType: type.identifier)) {
                imageAddFailed = true
            }
        }
        return true
    }

    /// 56 pt (Task 11 spec) — the entry's own first image when it has one, else the
    /// shared `NeutralCoverTile` (#117), never the old broken-image `photo` glyph.
    /// **Never the journal cover** (Image lifecycle rule: "Entry-row thumbs use the
    /// entry's own first image, never the cover").
    @ViewBuilder
    private var thumbnail: some View {
        if let leadingThumbnail = item.leadingThumbnail {
            AsyncCaptureImage(id: leadingThumbnail.id, load: {
                await model.thumbnailData(captureID: item.captureID, imageID: leadingThumbnail.id)
            }, loaded: { image in
                image
                    .resizable()
                    .scaledToFill()
            }, placeholder: {
                NeutralCoverTile(size: 56, glyph: nil, cornerRadius: 8)
            })
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityIdentifier("library.row.thumbnail")
            // A `NavigationLink`'s label flattens every child into ONE accessibility
            // element (`navigableRow`'s doc comment above), so `library.row.thumbnail`
            // is not independently queryable from a UI test; only the merged element's
            // LABEL is. This label is the thing a thumbnail-presence UI test can
            // actually assert on — same technique `CaptureUITests
            // .testRecordStopProducesFinishedEntry` uses for the duration text.
            .accessibilityLabel("Entry photo")
        } else {
            NeutralCoverTile(size: 56, glyph: nil, cornerRadius: 8)
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Date + weekday · duration or origin label, one line (Task 11 spec).
            HStack(spacing: 6) {
                Text(dateText)
                    .font(TypeRole.secondary.font.weight(.semibold))
                    .foregroundStyle(InkTone.ink.color)
                    .accessibilityIdentifier("library.row.date")

                // Weekday only at day precision (issue #48) — see
                // `PartialDate.weekdayText`. Abbreviated for the row; full name lives on
                // the detail screen.
                if let weekday = item.weekdayText() {
                    Text(weekday)
                        .font(TypeRole.label.font)
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityIdentifier("library.row.weekday")
                }

                if item.isBackdated {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(TypeRole.meta.font)
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityLabel("Backdated. Recorded \(recordedDateText).")
                        .accessibilityIdentifier("library.row.backdatedMarker")
                }

                if !item.degradations.isEmpty {
                    Image(systemName: "questionmark.circle")
                        .font(TypeRole.meta.font)
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityLabel(item.degradations.accessibilityReasons.joined(separator: ", "))
                        .accessibilityIdentifier("library.row.degradedMarker")
                }

                // #71: flagged, never blocked (owner ruling 4) — a marker only, never a
                // gate on any control or filter. #161: warning tone, 14 pt — the quiet
                // caption2/inkSecondary version was invisible at laptop distance.
                if item.isDatedOutsideJournalSpan {
                    Image(systemName: "calendar.badge.exclamationmark")
                        .font(.system(size: TypeScale.libraryOutOfSpanGlyph, weight: .semibold))
                        .foregroundStyle(InkTone.warning.color)
                        .accessibilityLabel("Dated outside this journal's range")
                        .accessibilityIdentifier("library.outOfSpan")
                }

                Spacer()

                // An entry with no audio says what it is ("Typed", "Photo", "Empty")
                // where a spoken one shows its duration, never `0:00`.
                if let originLabel = item.origin.label {
                    Text(originLabel)
                        .font(TypeRole.label.font.monospacedDigit())
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityIdentifier("library.row.origin")
                } else {
                    Text(durationText)
                        .font(TypeRole.label.font.monospacedDigit())
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityIdentifier("library.row.duration")
                }
            }

            if let snippet = item.snippet, !snippet.isEmpty {
                Text(snippet)
                    .font(TypeRole.reading.font)
                    .foregroundStyle(InkTone.ink.color)
                    .lineLimit(2)
                    .accessibilityIdentifier("library.row.snippet")
            }

            // Dropped when scoped to one journal — the journal is already named by
            // `LibraryCoverBand` above (Task 11 spec).
            if showsJournalName, let journalName = item.journal?.name {
                Text(journalName)
                    .font(TypeRole.meta.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
                    .accessibilityIdentifier("library.row.journal")
            }
        }
    }

    /// #125: an entry recorded this week also shows the time to the minute, so several
    /// readings in one day are told apart at a glance. Backdated rows are unaffected —
    /// see `EntryListItem.showsCaptureTime(now:calendar:)` for both rules.
    private var dateText: String { item.formattedLibraryRowDate(now: Date()) }
    private var recordedDateText: String { item.capturedAt.formatted(date: .abbreviated, time: .shortened) }
    private var durationText: String { CaptureCoordinator.formatDuration(item.durationSeconds) }
}

/// The journal's cover header band (Task 11, #117 — the dropped half of PR 3). Replaces
/// `JournalHeaderCard`. The whole band is the edit affordance, same "no separate Edit
/// button" rule `JournalHeaderCard` shipped with: cover, title and subtitle are one
/// button, and tapping anywhere on the band — including the "Add Cover" pill in the
/// coverless state — routes to the journal editor.
struct LibraryCoverBand: View {
    let name: String
    let cover: Data?
    /// `JournalPickerSheet.rowSubtitle`'s "range · N entries" string, already formatted —
    /// reused rather than re-deriving the same "date line · count" join here.
    let subtitle: String
    let onEdit: () -> Void

    static let height: CGFloat = 190

    var body: some View {
        Button(action: onEdit) {
            ZStack(alignment: .bottomLeading) {
                if let cover, let image = JournalCoverThumbnail.decode(cover) {
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.height)
                        .clipped()
                    // Bottom scrim so white title/subtitle text stays legible over any
                    // photograph, regardless of its own tones. Final-review finding 2:
                    // a flat 0→0.7 ramp from `.center` left only ~0.15–0.35 alpha where
                    // the 26-pt title actually sits, under the 3.0 large-text contrast
                    // floor over a pale photo. Explicit stops rising faster and higher
                    // (0.55 at the midpoint, 0.9 at the bottom) keep the top of the band
                    // clear while giving the text itself real ink behind it.
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0), location: 0.0),
                        .init(color: .black.opacity(0.55), location: 0.6),
                        .init(color: .black.opacity(0.9), location: 1.0),
                    ], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.height)
                    coverTitleBlock
                } else {
                    InkTone.paperInset.color
                        .frame(height: Self.height)
                    coverlessTitleBlock
                }
            }
        }
        .buttonStyle(.plain)
        .frame(height: Self.height)
        .clipped()
        .accessibilityIdentifier("journal.header")
        .accessibilityLabel(subtitle.isEmpty ? name : "\(name), \(subtitle)")
        .accessibilityHint("Edit this journal")
    }

    /// Cover-present state: white title over the scrim, no separate affordance —
    /// the whole photograph is already the button.
    private var coverTitleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name)
                .font(TypeRole.journalTitle.font.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(InkTone.studioInk.color)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(TypeRole.secondary.font)
                    .foregroundStyle(InkTone.studioInk.color)
            }
        }
        .padding(20)
    }

    /// Coverless state: ink title on quiet paper, plus the explicit "Add Cover" pill the
    /// spec calls for. The pill is decorative, not a second `Button` — the whole band is
    /// already one, and a nested control here would fire two actions on one tap.
    private var coverlessTitleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name)
                .font(TypeRole.journalTitle.font.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(InkTone.ink.color)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(TypeRole.secondary.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
            }
            Text("Add Cover")
                .font(TypeRole.label.font.weight(.semibold))
                .foregroundStyle(InkTone.accent.color)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(InkTone.paper.color, in: Capsule())
        }
        .padding(20)
    }
}
