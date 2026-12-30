import XCTest
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import Raconte

final class EntryActionTests: XCTestCase {
    func testTitles() {
        XCTAssertEqual(EntryAction.edit.title, "Edit")
        XCTAssertEqual(EntryAction.moveToJournal.title, "Move to Journal\u{2026}")
        XCTAssertEqual(EntryAction.moveToTrash.title, "Move to Trash")
        XCTAssertEqual(EntryAction.newJournal.title, "New Journal\u{2026}")
    }

    func testShortTitles() {
        XCTAssertEqual(EntryAction.edit.shortTitle, "Edit")
        XCTAssertEqual(EntryAction.moveToJournal.shortTitle, "Move")
        XCTAssertEqual(EntryAction.moveToTrash.shortTitle, "Trash")
        XCTAssertEqual(EntryAction.newJournal.shortTitle, "New Journal")
    }

    func testTrashProseSaysTheTrashWithACapital() {
        XCTAssertEqual(EntryAction.trashConfirmationOne, "Move this entry to the Trash?")
        XCTAssertEqual(EntryAction.trashConfirmation(count: 1), "Move 1 entry to the Trash?")
        XCTAssertEqual(EntryAction.trashConfirmation(count: 3), "Move 3 entries to the Trash?")
        XCTAssertEqual(EntryAction.trashFailedOne, "Couldn’t move this entry to the Trash")
        XCTAssertEqual(EntryAction.trashFailedSome, "Some entries couldn’t be moved to the Trash")
    }

    func testIcons() {
        XCTAssertEqual(EntryAction.edit.systemImage, "pencil")
        XCTAssertEqual(EntryAction.moveToJournal.systemImage, "book.closed")
        XCTAssertEqual(EntryAction.moveToTrash.systemImage, "trash")
        XCTAssertEqual(EntryAction.newJournal.systemImage, "plus")
    }

    func testEveryIconIsARealSymbol() {
        for action in EntryAction.allCases {
            #if canImport(UIKit)
            let image = UIImage(systemName: action.systemImage)
            #else
            let image = NSImage(systemSymbolName: action.systemImage, accessibilityDescription: nil)
            #endif
            XCTAssertNotNil(image, "\(action): no SF Symbol named \(action.systemImage)")
        }
    }
}
