import SwiftUI

/// The + button: a menu headed by the journal the entry goes into, with the three ways to
/// begin one.
struct NewEntryMenu: View {
    let target: NewEntryTarget
    /// "library" or "home": identifiers are "<prefix>.newEntry", ".write", ".photo", ".speak".
    let idPrefix: String
    let onWrite: () -> Void
    let onPhoto: () -> Void
    let onSpeak: () -> Void

    var body: some View {
        // An SF Symbol only in this label: a macOS `Menu` label paints any other image at its
        // intrinsic size.
        Menu {
            Section(target.header) {
                Button(action: onWrite) {
                    Label("Write", systemImage: "square.and.pencil")
                }
                .accessibilityIdentifier("\(idPrefix).newEntry.write")
                Button(action: onPhoto) {
                    Label("Photo", systemImage: "photo")
                }
                .accessibilityIdentifier("\(idPrefix).newEntry.photo")
                Button(action: onSpeak) {
                    Label("Speak", systemImage: "mic")
                }
                .accessibilityIdentifier("\(idPrefix).newEntry.speak")
            }
        } label: {
            Label("New Entry", systemImage: "plus")
        }
        .accessibilityIdentifier("\(idPrefix).newEntry")
    }
}
