import CloudKit

/// What About's Account row says after an iCloud account change. The change carries
/// the user's record id, which the row must not print.
enum SyncAccountWords {
    static func words(for change: CKSyncEngine.Event.AccountChange.ChangeType) -> String {
        switch change {
        case .signIn: "signed in"
        case .signOut: "signed out"
        case .switchAccounts: "switched accounts"
        @unknown default: "changed"
        }
    }
}
