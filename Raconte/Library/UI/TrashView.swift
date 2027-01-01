import SwiftUI

/// The Trash screen (M3 T5): everything soft-deleted, with the time it has left, Restore,
/// and a per-entry Delete Now.
///
/// Nothing here is alarming and nothing is hidden. The countdown is the whole contract —
/// "recoverable 30 days, then truly gone" is only true if the owner can see how many of
/// the thirty are left — and Restore is the primary action, sitting left of the
/// destructive one.
struct TrashView: View {
    let model: LibraryScreenModel
    /// What Esc does on this screen: `ContentView` passes it only while the Trash is the
    /// screen on top, so nil means Esc is not this screen's to take.
    var onEscape: (() -> Void)? = nil
    /// Opens a trashed entry, read-only. `ContentView` pushes it onto the detail path.
    var onOpenEntry: (String) -> Void = { _ in }

    /// The capture awaiting "Delete Now" confirmation. An item rather than a flag, so the
    /// dialog can name what it is about to destroy permanently.
    @State private var pendingPermanentDelete: EntryListItem?

    /// A permanent delete that reported failure. Surfaced, never swallowed — the owner
    /// hit exactly this on device with no feedback (the entry quietly stayed).
    @State private var permanentDeleteFailed = false

    /// A restore that reported failure — same swallowed-`try?` family.
    @State private var restoreFailed = false

    /// Boolean-flag confirmation idiom (`JournalEditorView`'s delete-journal dialog):
    /// there is nothing per-item to name here, so a flag is enough — the count comes
    /// straight from `model.trashed` at presentation time.
    @State private var showingEmptyTrashConfirmation = false

    /// A completed Empty Trash whose `failed` count is nonzero. Holds the count so the
    /// alert can say how many, not just that something went wrong — the same
    /// never-read-as-total-success discipline as `permanentDeleteFailed` above, applied
    /// to a batch instead of one entry.
    @State private var emptyTrashFailedCount: Int?

    /// Select mode (#128 Task 4) — its own selection, deliberately separate from the
    /// entry lists' (out of scope to select across the two screens at once). View-held,
    /// same reasoning as `LibraryView.selection`: nothing about it survives the view.
    @State private var selection = BulkSelection()
    /// Bulk Delete Now confirms — that one is not recoverable. Bulk Restore does not:
    /// it only ever puts entries back.
    @State private var confirmingBulkDeleteNow = false
    /// A completed bulk operation with a nonzero `failed` — both counts reported, the
    /// failed ids re-selected (see `finishBulkAction`).
    @State private var bulkFailure: BulkFailureReport?

    /// The unreadable-sidecar entry (#81) awaiting quarantine confirmation. An item
    /// rather than a flag, same reasoning as `pendingPermanentDelete`: the dialog names
    /// what it is about to move.
    @State private var pendingQuarantine: EntryListItem?
    /// A `quarantineUnreadable` call that threw — surfaced, never swallowed, same
    /// `try?`-with-a-flag family as `restoreFailed`/`permanentDeleteFailed` above.
    @State private var quarantineFailed = false

    private struct BulkFailureReport {
        var title: String
        var succeeded: Int
        var failed: Int
    }

    var body: some View {
        // Dialog groups live in helper functions, matching `LibraryView`'s split (one
        // monolithic modifier chain stops type-checking once a second mode joins it).
        withUnreadableDialogs(withBulkDialogs(withSingleEntryDialogs(screenBody)))
            // In Select mode Esc leaves the mode first, as its Done button does.
            .onEscape(enabled: onEscape != nil) {
                if selection.isActive {
                    selection = BulkSelection()
                } else {
                    onEscape?()
                }
            }
            .navigationTitle("Trash")
            .navigationSubtitle(selection.isActive ? selection.countLabel : "")
            // A rescan can take a selected row away (an inbound sync change, #260).
            .onChange(of: selectableIDs) { pruneSelection() }
            .task { await model.rescan() }
            .toolbar { toolbarContent }
    }

    private var screenBody: some View {
        VStack(spacing: 0) {
            if selection.isActive { selectionStrip }
            Group {
                // The unreadable-entries section (#81) must render whenever there is
                // something in it, whether or not `trashed` is — an archive can have a
                // corrupt sidecar and an otherwise-empty trash at the same time, and the
                // owner needs a way out of that state without a developer. So the plain
                // centered `trash.empty` placeholder only wins when BOTH are empty; any
                // other combination goes through the `List` below.
                if model.trashed.isEmpty && model.unreadableEntries.isEmpty {
                    emptyState
                } else {
                    List {
                        unreadableSection
                        Section {
                            if model.trashed.isEmpty {
                                Text("Trash is empty")
                                    .foregroundStyle(InkTone.inkSecondary.color)
                            } else {
                                ForEach(model.trashed) { item in
                                    if selection.isActive {
                                        selectableRow(item)
                                    } else {
                                        TrashEntryRow(item: item,
                                                      onRestore: {
                                                          Task {
                                                              if !(await model.restoreEntry(item.captureID)) {
                                                                  restoreFailed = true
                                                              }
                                                          }
                                                      },
                                                      onDeleteNow: { pendingPermanentDelete = item },
                                                      onOpen: { onOpenEntry(item.captureID) })
                                    }
                                }
                            }
                        } header: {
                            // #168: the deleted rows had no header, so they read as a
                            // continuation of the unreadable block. Same style as
                            // `unreadableSection`'s header; the identifier goes on the Text,
                            // never the Section (see the note there).
                            Text("Deleted entries · \(model.trashed.count) · "
                                 + "kept \(TrashPolicy.retentionDays) days")
                                .accessibilityIdentifier("trash.deleted.section")
                        }
                    }
                    .listStyle(.plain)
                    .accessibilityIdentifier("trash.list")
                }
            }
        }
    }

    // MARK: - Unreadable entries (#81 Task 6)

    @ViewBuilder
    private var unreadableSection: some View {
        if !model.unreadableEntries.isEmpty {
            // The identifier goes on the HEADER text alone, never on the `Section`
            // itself: a `Section`-level `.accessibilityIdentifier` cascades to every
            // descendant (header, each row, footer) and silently overwrites their own
            // — measured, not assumed, the same container-identifier trap
            // `TrashEntryRow`'s comment and `unreadableRow` below both call out. The
            // section's presence is what `trash.unreadable.section` names, so the
            // header carrying it is enough.
            //
            // #163: the block is visibly its own thing — inset ground and a warning bar
            // on every row, the explanation as the block's last row on the same ground,
            // and the count in the header — so it cannot read as the first few rows of
            // the trash below it (the owner's "why so many?" on the build 17 smoke).
            Section {
                ForEach(model.unreadableEntries) { item in
                    unreadableRow(item)
                        .listRowBackground(unreadableRowBackground)
                }
                Text("These entries’ settings files could not be read. Quarantine moves "
                     + "the whole entry, audio included, out of the library into the "
                     + "app’s quarantine folder. Nothing is deleted.")
                    .font(TypeRole.footnote.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
                    .listRowBackground(unreadableRowBackground)
                    .listRowSeparator(.hidden)
            } header: {
                Text("Unreadable entries · \(model.unreadableEntries.count)")
                    .accessibilityIdentifier("trash.unreadable.section")
            }
        }
    }

    /// #163: the block's ground with its warning bar — drawn in the row background so the
    /// bar spans the full row height at the true leading edge, which an overlay on the
    /// inset row content cannot do.
    private var unreadableRowBackground: some View {
        HStack(spacing: 0) {
            Rectangle().fill(InkTone.warning.color).frame(width: 3)
            InkTone.paperInset.color
        }
    }

    /// One row's own identifier goes on the row's CONTAINER with
    /// `.accessibilityElement(children: .contain)` — an identifier there otherwise
    /// overwrites its children's (repo memory: `TrashEntryRow`'s own comment above,
    /// and the container-identifier trap generally), which would make the
    /// `trash.unreadable.quarantine` button inside unreachable. `.contain` restores
    /// the children but empties the container's own accessibility label, so the label
    /// is set explicitly rather than left to auto-compute from the children's text.
    private func unreadableRow(_ item: EntryListItem) -> some View {
        let dateText = item.capturedAt.formatted(date: .abbreviated, time: .omitted)
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(dateText)
                    .font(.system(size: TypeScale.trashUnreadableTitle, weight: .semibold))
                Text("Entry settings unreadable")
                    .font(.system(size: TypeScale.libraryRowMeta))
                    .foregroundStyle(InkTone.inkSecondary.color)
            }
            Spacer()
            Button("Quarantine") {
                pendingQuarantine = item
            }
            .font(.system(size: TypeScale.trashUnreadableTitle))
            .buttonStyle(.borderless)
            .accessibilityIdentifier("trash.unreadable.quarantine")
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trash.unreadable.row")
        .accessibilityLabel("\(dateText) — entry settings unreadable")
    }

    /// Attached to the screen's outer view (matching `withSingleEntryDialogs`'/
    /// `withBulkDialogs`' own note): a `.confirmationDialog` on a `Section` silently
    /// never presents on iOS 26.
    private func withUnreadableDialogs(_ base: some View) -> some View {
        base
        .confirmationDialog(
            "Quarantine this entry?",
            isPresented: Binding(get: { pendingQuarantine != nil },
                                 set: { if !$0 { pendingQuarantine = nil } }),
            presenting: pendingQuarantine
        ) { item in
            Button("Quarantine") {
                let captureID = item.captureID
                pendingQuarantine = nil
                Task {
                    do {
                        try await model.quarantineUnreadable(captureID: captureID)
                    } catch {
                        quarantineFailed = true
                    }
                }
            }
            .accessibilityIdentifier("trash.unreadable.confirm")
            Button("Cancel", role: .cancel) { pendingQuarantine = nil }
        } message: { _ in
            Text("The whole entry, audio included, moves out of the library into the "
                 + "app’s quarantine folder. Nothing is deleted.")
        }
        .alert("Couldn’t quarantine this entry", isPresented: $quarantineFailed) {
            Button("OK") { quarantineFailed = false }
        } message: {
            Text("Try again, or restart the app.")
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if selection.isActive {
            ToolbarItem {
                Button("Done") { selection = BulkSelection() }
                    .accessibilityIdentifier("trash.selectDone")
            }
        } else {
            ToolbarItem {
                Button("Select") { selection.isActive = true }
                    .disabled(model.trashed.isEmpty)
                    .accessibilityIdentifier("trash.select")
            }
        }
        // Visible-but-disabled when there is nothing to empty — the journal-editor
        // disabled-delete idiom (#80 ruling 2): an absent control cannot be discovered,
        // let alone understood, so the button always exists and only `.disabled` moves.
        // Untouched by select mode (#128: "leave the whole-trash Empty Trash alone").
        ToolbarItem {
            Button("Empty Trash", role: .destructive) {
                showingEmptyTrashConfirmation = true
            }
            .disabled(model.trashed.isEmpty)
            .accessibilityIdentifier("trash.emptyAll")
        }
    }

    // MARK: - Select mode (#128 Task 4)

    private func selectableRow(_ item: EntryListItem) -> some View {
        Button {
            selection.toggle(item.captureID)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selection.isSelected(item.captureID)
                        ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selection.isSelected(item.captureID)
                        ? InkTone.accent.color : InkTone.inkSecondary.color)
                // Per-row Restore/Delete Now are hidden in this mode — the Select strip
                // owns both actions, and a live button inside the toggle target would
                // fire alongside the toggle.
                TrashEntryRow(item: item, showsActions: false,
                              onRestore: {}, onDeleteNow: {})
            }
        }
        .buttonStyle(.plain)
        // On the Button, the row's leaf control in this mode (`LibraryView
        // .selectableRow`'s flattening reasoning); the merged element's VALUE carries
        // the selection state for UI tests.
        .accessibilityIdentifier("trash.selectRow")
        .accessibilityValue(selection.isSelected(item.captureID) ? "selected" : "not selected")
    }

    private func entryCountText(_ count: Int) -> String {
        count == 1 ? "1 entry" : "\(count) entries"
    }

    /// Same epilogue as `LibraryView.finishBulkAction`: full success leaves select
    /// mode; partial failure stays in it with exactly the failed ids re-selected and
    /// both counts reported. Never plain success while something did not move.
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

    /// The ids Select All selects: every row in Trash.
    private var selectableIDs: [String] { model.trashed.map(\.captureID) }

    /// Same as `LibraryView.pruneSelection` (#260): drops the selected ids that no longer
    /// have a row, against the newest list. A partial failure's re-selection survives it,
    /// because an entry that could not be restored or deleted is still in Trash.
    private func pruneSelection() {
        guard !selection.isEmpty else { return }
        selection.keep(only: selectableIDs)
    }

    /// Select mode's controls, under the toolbar.
    private var selectionStrip: some View {
        SelectionStrip(
            selectAllIdentifier: "trash.selectAll",
            onSelectAll: { selection.selectAll(selectableIDs) },
            actions: [
                SelectionStripAction(id: "trash.bulkRestore",
                                     title: "Restore",
                                     systemImage: "arrow.uturn.backward",
                                     isDisabled: selection.isEmpty,
                                     perform: {
                                         let ids = selection.sortedIDs
                                         Task {
                                             finishBulkAction(await model.bulkRestore(ids),
                                                              failureTitle: "Some entries couldn’t be restored")
                                         }
                                     }),
                SelectionStripAction(id: "trash.bulkDeleteNow",
                                     title: "Delete Now",
                                     systemImage: "trash.slash",
                                     isDestructive: true,
                                     isDisabled: selection.isEmpty,
                                     perform: { confirmingBulkDeleteNow = true }),
            ])
    }

    /// #128's bulk Delete Now confirmation (naming the count — not recoverable) and
    /// the partial-failure alert.
    private func withBulkDialogs(_ base: some View) -> some View {
        base
        .confirmationDialog("Permanently delete \(entryCountText(selection.count))?",
                            isPresented: $confirmingBulkDeleteNow,
                            titleVisibility: .visible) {
            Button("Delete Permanently", role: .destructive) {
                confirmingBulkDeleteNow = false
                let ids = selection.sortedIDs
                Task {
                    finishBulkAction(await model.bulkDeletePermanently(ids),
                                     failureTitle: "Some entries couldn’t be deleted")
                }
            }
            .accessibilityIdentifier("trash.confirmBulkDeleteNow")
            Button("Cancel", role: .cancel) { confirmingBulkDeleteNow = false }
        } message: {
            Text("The audio and its transcript are erased. This can’t be undone.")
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

    /// The pre-#128 dialogs and alerts, moved out of `body` verbatim.
    private func withSingleEntryDialogs(_ base: some View) -> some View {
        base
        // Attached to the screen's outer view, never a `Section` or other child — a
        // `.confirmationDialog` on a `Section` silently never presents on iOS 26
        // (`JournalEditorView`'s delete-journal dialog carries the same note; #68's
        // class of bug).
        .confirmationDialog(
            model.trashed.count == 1
                ? "Permanently delete 1 entry?"
                : "Permanently delete \(model.trashed.count) entries?",
            isPresented: $showingEmptyTrashConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete All", role: .destructive) {
                showingEmptyTrashConfirmation = false
                Task {
                    let result = await model.emptyTrash()
                    // Leave Select mode: the selection would name deleted entries. The
                    // result carries counts, not ids, so failures can't be re-selected.
                    selection = BulkSelection()
                    if result.failed > 0 { emptyTrashFailedCount = result.failed }
                }
            }
            .accessibilityIdentifier("trash.confirmEmptyAll")
            Button("Cancel", role: .cancel) { showingEmptyTrashConfirmation = false }
        } message: {
            Text("The audio and its transcript are erased. This can’t be undone.")
        }
        // A partial failure must never read as total success (owner's own hit on the
        // single-entry path — see `permanentDeleteFailed` above). Bound to a count, not
        // a bare flag, so the alert can say how many rather than just that something
        // went wrong.
        .alert(
            emptyTrashFailedCount == 1
                ? "1 entry couldn’t be deleted"
                : "\(emptyTrashFailedCount ?? 0) entries couldn’t be deleted",
            isPresented: Binding(get: { emptyTrashFailedCount != nil },
                                 set: { if !$0 { emptyTrashFailedCount = nil } })
        ) {
            Button("OK") { emptyTrashFailedCount = nil }
        } message: {
            Text("Try again, or restart the app.")
        }
        .confirmationDialog(
            "Delete this recording permanently?",
            isPresented: Binding(get: { pendingPermanentDelete != nil },
                                 set: { if !$0 { pendingPermanentDelete = nil } }),
            presenting: pendingPermanentDelete
        ) { item in
            Button("Delete Permanently", role: .destructive) {
                pendingPermanentDelete = nil
                Task {
                    if !(await model.deleteEntryPermanently(item.captureID)) {
                        permanentDeleteFailed = true
                    }
                }
            }
            .accessibilityIdentifier("trash.confirmDeleteNow")
            Button("Cancel", role: .cancel) { pendingPermanentDelete = nil }
        } message: { _ in
            Text("The audio and its transcript are erased. This can’t be undone.")
        }
        .alert("Couldn’t delete this recording", isPresented: $permanentDeleteFailed) {
            Button("OK") { permanentDeleteFailed = false }
        } message: {
            Text("The files couldn’t be removed. Try again, or restart the app.")
        }
        .alert("Couldn’t restore this entry", isPresented: $restoreFailed) {
            Button("OK") { restoreFailed = false }
        } message: {
            Text("The change didn’t save. Try again.")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("Trash is empty")
                .font(TypeRole.headline.font)
            Text("Deleted entries stay here for \(TrashPolicy.retentionDays) days "
                 + "before they’re erased.")
                .font(TypeRole.label.font)
                .foregroundStyle(InkTone.inkSecondary.color)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("trash.empty")
    }
}

/// One trashed entry: what it was, when it was deleted, how long it has left, and the
/// two ways out.
struct TrashEntryRow: View {
    let item: EntryListItem
    /// `false` in select mode (#128): the Select strip owns Restore/Delete Now there,
    /// and a live button inside the row-as-toggle-target would fire alongside the
    /// toggle. Default `true` keeps every pre-#128 call site unchanged.
    var showsActions: Bool = true
    let onRestore: () -> Void
    let onDeleteNow: () -> Void
    /// Set: the row's text is a button that opens the entry. Nil in select mode, where
    /// the whole row is the toggle.
    var onOpen: (() -> Void)? = nil

    /// Read once per render rather than per label, so the two lines can never disagree
    /// about which day it is.
    private let now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let onOpen {
                // Restore and Delete Now stay outside the button, each its own target.
                Button(action: onOpen) {
                    summary
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .contain)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("trash.row.open")
                .accessibilityHint("Opens the entry")
            } else {
                summary
            }

            if showsActions {
                HStack(spacing: 16) {
                    Button("Restore", action: onRestore)
                        .accessibilityIdentifier("trash.row.restore")
                    Button("Delete Now", role: .destructive, action: onDeleteNow)
                        .accessibilityIdentifier("trash.row.deleteNow")
                }
                .font(TypeRole.label.font)
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 6)
        // No row-level identifier, deliberately: SwiftUI propagates a container's
        // `accessibilityIdentifier` down to every descendant, which overwrites the
        // children's own — measured, not assumed (the first cut of the UI test found
        // five elements all called `trash.row`). Rows are counted by
        // `trash.row.remaining` instead, which every row has exactly one of.
    }

    /// What the entry was and how long it has left.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.effectiveDate.formatted(date: .abbreviated, time: .omitted))
                    .font(TypeRole.secondary.font.weight(.semibold))
                    .accessibilityIdentifier("trash.row.date")
                Spacer()
                if let originLabel = item.origin.label {
                    Text(originLabel)
                        .font(TypeRole.label.font.monospacedDigit())
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityIdentifier("trash.row.origin")
                } else {
                    Text(CaptureCoordinator.formatDuration(item.durationSeconds))
                        .font(TypeRole.label.font.monospacedDigit())
                        .foregroundStyle(InkTone.inkSecondary.color)
                }
            }

            if let snippet = item.snippet, !snippet.isEmpty {
                Text(snippet)
                    .font(TypeRole.reading.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
                    .lineLimit(2)
            }

            Text(remainingText)
                .font(TypeRole.label.font)
                .foregroundStyle(InkTone.inkSecondary.color)
                .accessibilityIdentifier("trash.row.remaining")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// `trashedAt` is nil only for an item that left the trash between the scan and this
    /// render — a restore landing mid-frame. The row says the honest thing rather than
    /// inventing a countdown.
    private var remainingText: String {
        guard let trashedAt = item.trashedAt else { return "No longer in the Trash." }
        let days = TrashPolicy.daysRemaining(trashedAt: trashedAt, now: now)
        let deleted = trashedAt.formatted(date: .abbreviated, time: .omitted)
        switch days {
        case 0: return "Deleted \(deleted) · erased today"
        case 1: return "Deleted \(deleted) · 1 day left"
        default: return "Deleted \(deleted) · \(days) days left"
        }
    }
}
