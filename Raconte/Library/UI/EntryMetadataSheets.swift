import SwiftUI

/// The presentation state behind an entry's journal and date changes: the journal picker,
/// the "New Journal" alert that can follow it, the backdate sheet with its drafts, and the
/// failure alerts. The entry screen and the transcript editor each own one, so a sheet
/// one of them asks for can never be asked for by the other at the same time.
@Observable @MainActor
final class EntryMetadataPresenter {
    var showingJournalPicker = false
    /// Sheet-then-alert dance for `JournalPickerSheet`'s "New Journal…" row (Task 10, #18):
    /// set while the sheet is still dismissing, promoted into the alert by the sheet's
    /// `onDismiss:` once iOS has finished tearing it down.
    var pendingNewJournalPrompt = false
    var showingNewJournalPrompt = false
    var draftJournalName = ""

    var showingBackdatePicker = false
    var backdateDraft = Date()
    var backdatePrecisionDraft: DatePrecision = .day

    /// Writes that reported failure. Each names what didn't save.
    var moveFailed = false
    var backdateFailed = false
    var createFailed = false

    /// Any of this presenter's sheets or alerts is up, or about to be.
    var isPresenting: Bool {
        showingJournalPicker || pendingNewJournalPrompt || showingNewJournalPrompt
            || showingBackdatePicker || moveFailed || backdateFailed || createFailed
    }

    func openJournalPicker() {
        showingJournalPicker = true
    }

    /// Creates the journal named in the New Journal alert. A throw sets `createFailed`
    /// (#234); a blank name is not a failure, and Create is disabled for it.
    func createDraftJournal(in store: JournalStore) async -> Journal? {
        do {
            return try await store.create(name: draftJournalName)
        } catch JournalError.emptyName {
            return nil
        } catch {
            createFailed = true
            return nil
        }
    }

    /// Opens the backdate sheet pre-filled from the entry's current value.
    func openBackdate(for item: EntryListItem) {
        // `anchorDate`, not `effectiveDate`: both currently agree (there is no
        // "unnormalized" `Date` left to prefer — `PartialDate` never carried more
        // precision than it declares), but anchoring explicitly here keeps this call
        // site correct if `effectiveDate` ever grows a different rule.
        backdateDraft = item.originalDate?.anchorDate(calendar: .gregorianCurrent) ?? item.capturedAt
        backdatePrecisionDraft = item.originalDatePrecision
        showingBackdatePicker = true
    }
}

/// Attaches the journal picker, the "New Journal" alert, the backdate sheet and the
/// failure alerts that `EntryMetadataPresenter` drives. Every change is written when it is
/// made — the editor that uses this can be popped without warning. `onChanged` runs after
/// each write, whether or not it succeeded, except on the New Journal path: a create that
/// fails shows its own alert and returns without calling it, since nothing changed.
///
/// Attach it to the screen's outer view, never a Form/List Section (a `.sheet` on a Section
/// silently never presents on iOS 26).
struct EntryMetadataSheets: ViewModifier {
    @Bindable var presenter: EntryMetadataPresenter
    let model: LibraryScreenModel
    let item: EntryListItem
    let idPrefix: String
    let onChanged: () async -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $presenter.showingJournalPicker, onDismiss: {
                guard presenter.pendingNewJournalPrompt else { return }
                presenter.pendingNewJournalPrompt = false
                presenter.draftJournalName = ""
                presenter.showingNewJournalPrompt = true
            }) {
                JournalPickerSheet(
                    journals: model.journals,
                    covers: model.journalCovers,
                    currentJournalID: item.journalID,
                    dateLine: { model.dateLine(forJournal: $0) },
                    entryCount: { model.entryCount(forJournal: $0) },
                    onSelect: { journalID in
                        // Choosing the entry's own journal closes the sheet and writes nothing.
                        guard journalID != item.journalID else { return }
                        Task {
                            if !(await model.moveEntry(item.captureID, toJournal: journalID)) {
                                presenter.moveFailed = true
                            }
                            await onChanged()
                        }
                    },
                    onNewJournal: { presenter.pendingNewJournalPrompt = true })
            }
            // Creates through `model.journalStore` directly, then `model.rescan()` before
            // moving the entry so the new journal is durable first — the same ordering
            // `CaptureScreenModel.createJournal` uses. The name handed in is unused: the
            // presenter reads its own `draftJournalName`, which the prompt's field edits.
            .newJournalPrompt(isPresented: $presenter.showingNewJournalPrompt,
                              name: $presenter.draftJournalName, idPrefix: idPrefix) { _ in
                Task {
                    guard let created = await presenter.createDraftJournal(in: model.journalStore) else { return }
                    await model.rescan()
                    if !(await model.moveEntry(item.captureID, toJournal: created.id)) {
                        presenter.moveFailed = true
                    }
                    await onChanged()
                }
            }
            .sheet(isPresented: $presenter.showingBackdatePicker) { backdateSheet }
            .alert("Couldn’t create the journal", isPresented: $presenter.createFailed) {
                Button("OK") { presenter.createFailed = false }
            } message: {
                Text("The journal didn’t save. Try again.")
            }
            .alert("Couldn’t move this entry", isPresented: $presenter.moveFailed) {
                Button("OK") { presenter.moveFailed = false }
            } message: {
                Text("The change didn’t save. Try again.")
            }
            .alert("Couldn’t save the backdate", isPresented: $presenter.backdateFailed) {
                Button("OK") { presenter.backdateFailed = false }
            } message: {
                Text("The change didn’t save. Try again.")
            }
    }

    private var backdateSheet: some View {
        NavigationStack {
            PrecisionDatePicker(date: $presenter.backdateDraft, precision: $presenter.backdatePrecisionDraft,
                                idPrefix: idPrefix, dayPickerStyle: .graphical)
                .padding()
                .navigationTitle("Backdate")
                .toolbar {
                    if item.isBackdated {
                        ToolbarItem(placement: .destructiveAction) {
                            Button("Remove backdate", role: .destructive) {
                                presenter.showingBackdatePicker = false
                                Task {
                                    if !(await model.setBackdate(item.captureID, to: nil)) {
                                        presenter.backdateFailed = true
                                    }
                                    await onChanged()
                                }
                            }
                            .accessibilityIdentifier("\(idPrefix).clearBackdateButton")
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let date = presenter.backdateDraft
                            let precision = presenter.backdatePrecisionDraft
                            presenter.showingBackdatePicker = false
                            Task {
                                if !(await model.setBackdate(item.captureID, to: date, precision: precision)) {
                                    presenter.backdateFailed = true
                                }
                                await onChanged()
                            }
                        }
                        .accessibilityIdentifier("\(idPrefix).backdateSave")
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { presenter.showingBackdatePicker = false }
                    }
                }
        }
    }
}
