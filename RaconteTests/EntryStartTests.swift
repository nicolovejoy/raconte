import XCTest
@testable import Raconte

/// How an entry screen begins, and which beginnings may discard an entry left untouched.
final class EntryStartTests: XCTestCase {
    func testOnlyANewEntryMayBeDiscardedIfUntouched() {
        XCTAssertFalse(EntryStart.reading.discardsIfUntouched,
                       "an entry opened from a list is never discarded, however empty")
        XCTAssertTrue(EntryStart.writing.discardsIfUntouched)
        XCTAssertTrue(EntryStart.addingPhoto.discardsIfUntouched)
    }

    func testAnEntryDestinationStartsReadingByDefault() {
        XCTAssertEqual(LibraryDestination.entry("X"), .entry("X", highlight: nil, start: .reading))
    }

    func testAWritingStartIsADifferentDestination() {
        XCTAssertNotEqual(LibraryDestination.entry("X", start: .writing), .entry("X"))
    }
}
