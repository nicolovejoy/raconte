import SwiftUI

extension View {
    /// Runs `perform` when Esc is pressed, while `enabled`. Only one such button may be live in
    /// the window at a time, and a screen under a pushed one stays alive on the Mac, so a screen
    /// passes `enabled: false` whenever something is pushed over it, and whenever a sheet,
    /// alert or cover is presented over it: on iPad a sheet shares the window, so this button
    /// would stay live underneath and pop the screen the sheet belongs to.
    ///
    /// The button is invisible rather than `.hidden()`, which would take its shortcut with it,
    /// and absent rather than `.disabled`, which may still claim the key.
    func onEscape(enabled: Bool = true, perform: @escaping () -> Void) -> some View {
        background {
            if enabled {
                Button("Back", action: perform)
                    .keyboardShortcut(.cancelAction)       // Esc
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }
}
