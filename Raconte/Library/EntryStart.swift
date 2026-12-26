import Foundation

/// How an entry screen begins. Every way of opening an existing entry is `.reading`; only
/// New Entry starts anywhere else, because only an entry made in this visit may be thrown
/// away when the owner leaves it with nothing in it.
enum EntryStart: Hashable, Sendable {
    /// The entry's reading view. Opened from a list, Search, paging or a capture receipt.
    case reading
    /// New Entry > Write: the screen opens its editor at once.
    case writing
    /// New Entry > Photo: the screen opens the image picker at once.
    case addingPhoto

    /// Whether leaving the entry with nothing in it deletes it. True only for an entry New
    /// Entry just made; an entry opened any other way is kept however empty it is.
    var discardsIfUntouched: Bool {
        switch self {
        case .reading: false
        case .writing, .addingPhoto: true
        }
    }
}
