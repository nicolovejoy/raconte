/// The words and icon for each action that appears in more than one place, so every
/// menu, button and sheet names it the same way.
enum EntryAction: CaseIterable, Sendable {
    case edit, moveToJournal, moveToTrash, newJournal

    static let trashConfirmationOne = "Move this entry to the Trash?"
    static let trashFailedOne = "Couldn’t move this entry to the Trash"
    static let trashFailedSome = "Some entries couldn’t be moved to the Trash"

    static func trashConfirmation(count: Int) -> String {
        "Move \(count) \(count == 1 ? "entry" : "entries") to the Trash?"
    }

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
