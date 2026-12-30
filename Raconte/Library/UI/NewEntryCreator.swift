import SwiftUI

/// Begins an entry from the +'s Write or Photo, for every screen that shows the menu. The
/// screen holds one and attaches `newEntryFailureAlert` to its outer view.
@MainActor
@Observable
final class NewEntryCreator {
    /// The blank entry could not be written, so there is nothing to open.
    var failed = false
    /// A creation is under way. Early in a launch it can wait on crash recovery, and a
    /// second press in that time must not make a second entry.
    @ObservationIgnored private var isCreating = false

    /// Makes a blank entry in the journal the menu names and hands its id to `open`.
    /// `scopeJournal` is the journal whose list is on screen, nil on Home and in All Entries.
    func create(scopeJournal: Journal?, library: LibraryScreenModel, capture: CaptureScreenModel,
                open: @escaping (String) -> Void) {
        guard !isCreating else { return }
        isCreating = true
        Task {
            defer { isCreating = false }
            let target = await NewEntryTarget.settled(
                scopeJournal: scopeJournal,
                journals: {
                    NewEntryTarget.Journals(lastUsedJournalID: capture.selectedJournalID,
                                            library: library.journals,
                                            libraryUnreadable: library.journalsUnreadable,
                                            capture: capture.journals)
                },
                bootstrap: { await capture.bootstrap() })
            if let captureID = await library.createBlankEntry(journalID: target.journalID) {
                open(captureID)
            } else {
                failed = true
            }
        }
    }
}

extension View {
    /// Says that a new entry could not be made. Goes on the screen's outer view.
    func newEntryFailureAlert(_ creator: NewEntryCreator) -> some View {
        @Bindable var creator = creator
        return alert("Couldn’t create a new entry", isPresented: $creator.failed) {
            Button("OK") { creator.failed = false }
        } message: {
            Text("The change didn’t save. Try again.")
        }
    }
}
