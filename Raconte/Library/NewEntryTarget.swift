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
}
