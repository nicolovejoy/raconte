import SwiftUI

extension View {
    /// The New Journal alert: a name field, Create (disabled for a blank name) and Cancel.
    /// `onCreate` receives the typed name; the caller creates and reports its own failure.
    /// Cancel clears the name, then calls `onCancel`.
    ///
    /// Attach it to the screen's outer view.
    func newJournalPrompt(isPresented: Binding<Bool>, name: Binding<String>, idPrefix: String,
                          onCancel: @escaping () -> Void = {},
                          onCreate: @escaping (String) -> Void) -> some View {
        alert(EntryAction.newJournal.shortTitle, isPresented: isPresented) {
            // `.foregroundStyle(Color.primary)`: an alert draws on the system's own light
            // material, but its content is a builder nested inside the calling view, which
            // may set a white foreground (the capture surface does). Without this the typed
            // name is white on white.
            TextField("Journal name", text: name)
                .foregroundStyle(Color.primary)
                .accessibilityIdentifier("\(idPrefix).newJournalNameField")
            Button("Create") { onCreate(name.wrappedValue) }
                .disabled(JournalRegistry.isBlankName(name.wrappedValue))
            Button("Cancel", role: .cancel) {
                name.wrappedValue = ""
                onCancel()
            }
        }
    }
}
