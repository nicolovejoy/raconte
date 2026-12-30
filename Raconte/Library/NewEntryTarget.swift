/// The journal a new entry files into, as the + button names it.
struct NewEntryTarget: Equatable, Sendable {
    let journalID: String?
    let journalName: String?

    /// "New entry in <name>", or "New entry" when no journal can be named.
    var header: String {
        journalName.map { "New entry in \($0)" } ?? "New entry"
    }

    /// `scopeJournal` is the journal whose list is on screen, nil on Home and in All Entries.
    static func resolve(scopeJournal: Journal?, lastUsedJournalID: String?, journals: [Journal]) -> NewEntryTarget {
        // The scoped journal is taken as given: `journals` may not list it yet.
        let journal = scopeJournal ?? journals.first { $0.id == lastUsedJournalID }
        return NewEntryTarget(journalID: journal?.id, journalName: journal?.name)
    }

    /// What `settled` reads: the library's journal list, which may not be loaded, and the
    /// capture model's, which `bootstrap` fills from the registry in its first step.
    struct Journals {
        var lastUsedJournalID: String?
        var library: [Journal]
        var libraryUnreadable: Bool
        var capture: [Journal]
    }

    /// The target to file into. Early in a launch the library's journals are not loaded yet
    /// and name none; then this waits for `bootstrap` and reads `journals` again. That does
    /// not guarantee the library's list: bootstrap ends with a rescan, and one overtaken by
    /// another rescan publishes nothing. So after the wait an empty list that is not marked
    /// unreadable gives way to the capture model's. Before the wait it does not, because an
    /// entry must not be made while launch recovery runs. A target that still names no
    /// journal means an Unfiled entry.
    @MainActor
    static func settled(scopeJournal: Journal?, journals: @MainActor () -> Journals,
                        bootstrap: @MainActor () async -> Void) async -> NewEntryTarget {
        let before = journals()
        let target = resolve(scopeJournal: scopeJournal, lastUsedJournalID: before.lastUsedJournalID,
                             journals: before.library)
        guard target.journalID == nil else { return target }
        await bootstrap()
        let after = journals()
        let useCapture = after.library.isEmpty && !after.libraryUnreadable
        return resolve(scopeJournal: scopeJournal, lastUsedJournalID: after.lastUsedJournalID,
                       journals: useCapture ? after.capture : after.library)
    }
}
