/// The words and icon for each action that appears in more than one place, so every
/// menu, button and sheet names it the same way.
enum EntryAction: CaseIterable, Sendable {
    case edit, moveToJournal, moveToTrash, newJournal

    var title: String {
        switch self {
        case .edit: "Edit"
        case .moveToJournal: "Move to Journal\u{2026}"
        case .moveToTrash: "Move to Trash"
        case .newJournal: "New Journal\u{2026}"
        }
    }

    /// For places with room for one short label.
    var shortTitle: String {
        switch self {
        case .edit: "Edit"
        case .moveToJournal: "Move"
        case .moveToTrash: "Trash"
        case .newJournal: "New Journal"
        }
    }

    var systemImage: String {
        switch self {
        case .edit: "pencil"
        case .moveToJournal: "book.closed"
        case .moveToTrash: "trash"
        case .newJournal: "plus"
        }
    }
}
