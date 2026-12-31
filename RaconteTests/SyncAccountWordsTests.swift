import CloudKit
import XCTest
@testable import Raconte

final class SyncAccountWordsTests: XCTestCase {

    private let user = CKRecord.ID(recordName: "_0123456789abcdef")
    private let other = CKRecord.ID(recordName: "_fedcba9876543210")

    func testEachChangeHasPlainWords() {
        XCTAssertEqual(SyncAccountWords.words(for: .signIn(currentUser: user)), "signed in")
        XCTAssertEqual(SyncAccountWords.words(for: .signOut(previousUser: user)), "signed out")
        XCTAssertEqual(SyncAccountWords.words(for: .switchAccounts(previousUser: user, currentUser: other)),
                       "switched accounts")
    }

    func testNoChangePrintsARecordID() {
        let all: [CKSyncEngine.Event.AccountChange.ChangeType] = [
            .signIn(currentUser: user), .signOut(previousUser: user),
            .switchAccounts(previousUser: user, currentUser: other),
        ]
        for change in all {
            let words = SyncAccountWords.words(for: change)
            XCTAssertFalse(words.contains("0123456789abcdef"), words)
            XCTAssertFalse(words.contains("fedcba9876543210"), words)
            XCTAssertFalse(words.contains("CKRecordID"), words)
        }
    }
}
