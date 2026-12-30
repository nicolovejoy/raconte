/// What the library's journal picker is moving: ids, never row positions. The list can
/// change while the picker is up, so a request fixes its entries when it is made.
struct LibraryMoveRequest: Equatable, Identifiable {
    /// Sorted, and only ids that were in the list.
    let captureIDs: [String]
    /// The one journal every entry is in. Nil when they are in different journals, or
    /// when any of them is unfiled.
    let currentJournalID: String?

    var id: String { captureIDs.joined(separator: ",") }
    var isBulk: Bool { captureIDs.count > 1 }
    /// The picker's title. A bulk move states how many entries it moves, the one place a
    /// wrong selection would otherwise go unseen (owner, 2026-12-28).
    var pickerTitle: String {
        isBulk ? "Move \(captureIDs.count) entries" : JournalPickerSheet.defaultTitle
    }

    /// Drops ids not found in `items`; nil when none is left.
    init?(captureIDs: [String], items: [EntryListItem]) {
        let wanted = Set(captureIDs)
        let found = items.filter { wanted.contains($0.captureID) }
        guard let first = found.first else { return nil }
        self.captureIDs = found.map(\.captureID).sorted()
        currentJournalID = found.allSatisfy { $0.journalID == first.journalID } ? first.journalID : nil
    }
}
