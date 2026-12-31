import XCTest

/// #128 Task 5: the bulk round trip, end to end — enter select mode in All Entries,
/// select two of the marker seed's three entries, bulk-trash them (confirming the
/// count-named dialog), verify both are gone from the list and present in Trash, then
/// bulk-restore them from Trash's own select mode and verify the library is whole again.
/// Two more tests move entries through the journal picker: one from a row's swipe, and two
/// from the Select strip.
///
/// Screens are reached with `openPlace` only — never a hard-coded navigation tap.
/// Row selection is POSITION-based (boundBy), never content-based, same discipline as
/// `EntryPagingUITests`: the seed's three entries order deterministically and this test
/// does not need to know which is which.
final class BulkSelectUITests: XCTestCase {

    private var testID = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        testID = UUID().uuidString
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RACONTE_UITEST_ID"] = testID
        // Three entries with real transcripts — enough rows to select two and still
        // have a third proving the bulk action did not over-reach.
        app.launchEnvironment["RACONTE_UITEST_SEED_MARKER_ENTRY"] = "1"
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func elements(_ app: XCUIApplication, _ identifier: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: identifier)
    }

    /// Polls, like `EntryPagingUITests`' helper of the same name.
    private func waitUntil(_ timeout: TimeInterval = 20, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line,
                           _ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() {
            if Date() > deadline { XCTFail(message, file: file, line: line); return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
    }

    func testBulkTrashTwoEntriesThenBulkRestoreThemFromTrash() {
        let app = launchApp()
        openPlace(app, "sidebar.allEntries")

        let entryLinks = elements(app, "library.entryLink")
        XCTAssertTrue(entryLinks.element(boundBy: 2).waitForExistence(timeout: 20),
                      "the marker seed provides three entries; fewer means the seed changed")

        // Enter select mode and select the top two rows.
        element(app, "library.select").tap()
        let selectRows = elements(app, "library.selectRow")
        XCTAssertTrue(selectRows.element(boundBy: 2).waitForExistence(timeout: 10),
                      "select mode must re-render every row as a toggling row")
        selectRows.element(boundBy: 0).tap()
        selectRows.element(boundBy: 1).tap()
        waitUntil(10, "the count must name exactly the two selected rows") {
            selectionCountText(app, 2).exists
        }

        // Bulk trash, through the count-naming confirmation.
        element(app, "library.bulkTrash").tap()
        let confirm = element(app, "library.confirmBulkTrash")
        XCTAssertTrue(confirm.waitForExistence(timeout: 10),
                      "the bulk trash confirmation must present")
        confirm.tap()

        // Full success leaves select mode: navigable rows return, and only one remains.
        waitUntil(20, "exactly one entry must remain in the library after the bulk trash") {
            entryLinks.element(boundBy: 0).exists && !entryLinks.element(boundBy: 1).exists
        }

        // Both trashed entries are in Trash.
        openPlace(app, "sidebar.trash")
        let trashRows = elements(app, "trash.row.remaining")
        XCTAssertTrue(trashRows.element(boundBy: 1).waitForExistence(timeout: 20),
                      "both bulk-trashed entries must appear in Trash")
        XCTAssertFalse(trashRows.element(boundBy: 2).exists,
                       "only the two selected entries may have been trashed")

        // Bulk restore from Trash's own select mode (no confirmation — restore only
        // ever puts entries back).
        element(app, "trash.select").tap()
        let trashSelectRows = elements(app, "trash.selectRow")
        XCTAssertTrue(trashSelectRows.element(boundBy: 1).waitForExistence(timeout: 10),
                      "Trash select mode must re-render every row as a toggling row")
        trashSelectRows.element(boundBy: 0).tap()
        trashSelectRows.element(boundBy: 1).tap()
        element(app, "trash.bulkRestore").tap()

        XCTAssertTrue(element(app, "trash.empty").waitForExistence(timeout: 20),
                      "restoring both entries must leave the Trash empty")

        // And the library is whole again.
        openPlace(app, "sidebar.allEntries")
        waitUntil(20, "all three entries must be back after the bulk restore") {
            entryLinks.element(boundBy: 2).exists
        }
    }

    /// Every Select mode control sits in one strip above the list, with the count under
    /// the title, above the strip.
    func testSelectControlsSitInOneStripAboveTheList() {
        let app = launchApp()
        openPlace(app, "sidebar.allEntries")
        XCTAssertTrue(elements(app, "library.entryLink").element(boundBy: 2).waitForExistence(timeout: 20),
                      "the marker seed provides three entries; fewer means the seed changed")
        XCTAssertFalse(selectionCountText(app, 0).exists, "no count outside Select mode")

        element(app, "library.select").tap()
        let selectRows = elements(app, "library.selectRow")
        XCTAssertTrue(selectRows.element(boundBy: 2).waitForExistence(timeout: 10),
                      "select mode must re-render every row as a toggling row")

        let selectAll = element(app, "library.selectAll")
        let bulkMove = element(app, "library.bulkMove")
        let bulkTrash = element(app, "library.bulkTrash")
        let firstRowTop = selectRows.element(boundBy: 0).frame.minY
        for button in [selectAll, bulkMove, bulkTrash] {
            XCTAssertTrue(button.exists, "a strip button is missing")
            XCTAssertLessThanOrEqual(button.frame.maxY, firstRowTop, "\(button.identifier) is not above the list")
        }
        XCTAssertLessThanOrEqual(selectAll.frame.maxX, bulkMove.frame.minX)
        XCTAssertLessThanOrEqual(bulkMove.frame.maxX, bulkTrash.frame.minX)
        XCTAssertEqual(selectAll.frame.midY, bulkMove.frame.midY, accuracy: 2)
        XCTAssertEqual(bulkMove.frame.midY, bulkTrash.frame.midY, accuracy: 2)
        XCTAssertEqual(selectAll.frame.midY, bulkTrash.frame.midY, accuracy: 2)

        XCTAssertTrue(selectionCountText(app, 0).waitForExistence(timeout: 10), "no count with nothing selected")
        XCTAssertFalse(bulkMove.isEnabled)
        XCTAssertFalse(bulkTrash.isEnabled)
        XCTAssertTrue(selectAll.isEnabled)

        selectRows.element(boundBy: 0).tap()
        selectRows.element(boundBy: 1).tap()
        XCTAssertTrue(selectionCountText(app, 2).waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(selectionCountText(app, 2).frame.maxY, selectAll.frame.minY,
                                 "the count belongs in the toolbar, above the strip")
        XCTAssertTrue(bulkMove.isEnabled)

        selectAll.tap()
        XCTAssertTrue(selectionCountText(app, 3).waitForExistence(timeout: 10))
        for index in 0..<3 {
            XCTAssertEqual(selectRows.element(boundBy: index).value as? String, "selected")
        }

        element(app, "library.selectDone").tap()
        waitUntil(10, "Done must take the count and the strip away") {
            !selectionCountText(app, 3).exists && !selectionCountText(app, 0).exists && !selectAll.exists
        }
    }

    /// Trash's Select mode uses the same strip, with Restore and Delete Now at the
    /// right, and Select All takes every deleted entry.
    func testTrashSelectControlsSitInOneStripAndSelectAllTakesEveryRow() {
        let app = launchApp()
        openPlace(app, "sidebar.allEntries")
        XCTAssertTrue(elements(app, "library.entryLink").element(boundBy: 2).waitForExistence(timeout: 20),
                      "the marker seed provides three entries; fewer means the seed changed")
        element(app, "library.select").tap()
        let selectRows = elements(app, "library.selectRow")
        XCTAssertTrue(selectRows.element(boundBy: 1).waitForExistence(timeout: 10),
                      "select mode must re-render every row as a toggling row")
        selectRows.element(boundBy: 0).tap()
        selectRows.element(boundBy: 1).tap()
        element(app, "library.bulkTrash").tap()
        let confirm = element(app, "library.confirmBulkTrash")
        XCTAssertTrue(confirm.waitForExistence(timeout: 10),
                      "the bulk trash confirmation must present")
        confirm.tap()

        openPlace(app, "sidebar.trash")
        XCTAssertTrue(elements(app, "trash.row.remaining").element(boundBy: 1).waitForExistence(timeout: 20),
                      "both bulk-trashed entries must appear in Trash")
        XCTAssertFalse(selectionCountText(app, 0).exists, "no count outside Select mode")

        element(app, "trash.select").tap()
        let trashSelectRows = elements(app, "trash.selectRow")
        XCTAssertTrue(trashSelectRows.element(boundBy: 1).waitForExistence(timeout: 10),
                      "Trash select mode must re-render every row as a toggling row")

        let selectAll = element(app, "trash.selectAll")
        let restore = element(app, "trash.bulkRestore")
        let deleteNow = element(app, "trash.bulkDeleteNow")
        let firstRowTop = trashSelectRows.element(boundBy: 0).frame.minY
        for button in [selectAll, restore, deleteNow] {
            XCTAssertTrue(button.exists, "a strip button is missing")
            XCTAssertLessThanOrEqual(button.frame.maxY, firstRowTop, "\(button.identifier) is not above the list")
        }
        XCTAssertLessThanOrEqual(selectAll.frame.maxX, restore.frame.minX)
        XCTAssertLessThanOrEqual(restore.frame.maxX, deleteNow.frame.minX)

        XCTAssertTrue(selectionCountText(app, 0).waitForExistence(timeout: 10), "no count with nothing selected")
        XCTAssertFalse(restore.isEnabled)
        XCTAssertFalse(deleteNow.isEnabled)
        XCTAssertTrue(selectAll.isEnabled)

        selectAll.tap()
        XCTAssertTrue(selectionCountText(app, 2).waitForExistence(timeout: 10))
        for index in 0..<2 {
            XCTAssertEqual(trashSelectRows.element(boundBy: index).value as? String, "selected")
        }
        XCTAssertTrue(restore.isEnabled)
        XCTAssertTrue(deleteNow.isEnabled)

        restore.tap()
        XCTAssertTrue(element(app, "trash.empty").waitForExistence(timeout: 20),
                      "restoring every entry must leave the Trash empty")
    }

    /// Empty Trash takes every entry, so it takes the selection and the mode with it:
    /// nothing may still name or act on an entry that no longer exists.
    func testEmptyTrashLeavesSelectMode() {
        let app = launchApp()
        openPlace(app, "sidebar.allEntries")
        XCTAssertTrue(elements(app, "library.entryLink").element(boundBy: 2).waitForExistence(timeout: 20),
                      "the marker seed provides three entries; fewer means the seed changed")
        element(app, "library.select").tap()
        let selectRows = elements(app, "library.selectRow")
        XCTAssertTrue(selectRows.element(boundBy: 1).waitForExistence(timeout: 10),
                      "select mode must re-render every row as a toggling row")
        selectRows.element(boundBy: 0).tap()
        selectRows.element(boundBy: 1).tap()
        element(app, "library.bulkTrash").tap()
        let confirm = element(app, "library.confirmBulkTrash")
        XCTAssertTrue(confirm.waitForExistence(timeout: 10),
                      "the bulk trash confirmation must present")
        confirm.tap()

        openPlace(app, "sidebar.trash")
        XCTAssertTrue(elements(app, "trash.row.remaining").element(boundBy: 1).waitForExistence(timeout: 20),
                      "both bulk-trashed entries must appear in Trash")
        element(app, "trash.select").tap()
        let selectAll = element(app, "trash.selectAll")
        XCTAssertTrue(selectAll.waitForExistence(timeout: 10), "no Select All in Trash's Select mode")
        selectAll.tap()
        XCTAssertTrue(selectionCountText(app, 2).waitForExistence(timeout: 10))

        let emptyAll = app.buttons["trash.emptyAll"].firstMatch
        XCTAssertTrue(emptyAll.waitForExistence(timeout: 10), "no Empty Trash button")
        emptyAll.tap()
        let confirmEmptyAll = app.buttons["trash.confirmEmptyAll"].firstMatch
        XCTAssertTrue(confirmEmptyAll.waitForExistence(timeout: 10), "no Empty Trash confirmation")
        confirmEmptyAll.tap()

        XCTAssertTrue(element(app, "trash.empty").waitForExistence(timeout: 20),
                      "Empty Trash must leave the Trash empty")
        waitUntil(10, "Empty Trash must take the strip away") { !selectAll.exists }
        XCTAssertFalse(selectionCountText(app, 2).exists, "the count still names deleted entries")
    }

    /// A selection belongs to the list it was made in: opening another journal from the
    /// sidebar must not carry Select mode, or the selected ids, across.
    func testSwitchingJournalsLeavesSelectMode() {
        let app = launchApp()
        createDestinationJournal(app)

        // Two entries into one new journal, the third into the other.
        openPlace(app, "sidebar.allEntries")
        let entryLinks = elements(app, "library.entryLink")
        XCTAssertTrue(entryLinks.element(boundBy: 2).waitForExistence(timeout: 20),
                      "the marker seed provides three entries; fewer means the seed changed")
        moveTopTwoRows(app)
        element(app, "journalPicker.new").tap()
        createJournal(app, named: "Blue rabbit 2027")
        waitUntil(20, "a finished move must leave select mode") {
            !self.element(app, "library.selectAll").exists
        }
        entryLinks.element(boundBy: 2).swipeLeft()
        let move = app.buttons["library.row.moveSwipe"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5), "swipe revealed no Move action")
        move.tap()
        let destination = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'journalPicker.row.' AND label BEGINSWITH 'Green heron 2027'")).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 10), "the picker does not list the other journal")
        destination.tap()
        waitUntil(20, "the swiped row never took the chosen journal") {
            entryLinks.element(boundBy: 2).exists
                && entryLinks.element(boundBy: 2).label.contains("Green heron 2027")
        }

        let source = journalRow(app, named: "Blue rabbit 2027")
        XCTAssertTrue(source.waitForExistence(timeout: 15), "the picker's New Journal made no journal")
        source.tap()
        waitUntil(20, "the first journal must hold two entries") { entryLinks.count == 2 }
        element(app, "library.select").tap()
        let selectRows = elements(app, "library.selectRow")
        XCTAssertTrue(selectRows.element(boundBy: 1).waitForExistence(timeout: 10))
        selectRows.element(boundBy: 0).tap()
        XCTAssertTrue(selectionCountText(app, 1).waitForExistence(timeout: 10))

        let target = journalRow(app, named: "Green heron 2027")
        XCTAssertTrue(target.waitForExistence(timeout: 15))
        target.tap()
        waitUntil(20, "the second journal's one entry never appeared") {
            entryLinks.count == 1 || selectRows.count == 1
        }
        XCTAssertFalse(element(app, "library.selectAll").exists,
                       "Select mode followed into another journal")
        XCTAssertFalse(selectionCountText(app, 1).exists,
                       "the count names an entry of the journal left behind")
    }

    /// Selects the top two rows of the list on screen and taps the strip's Move.
    private func moveTopTwoRows(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        element(app, "library.select").tap()
        let selectRows = elements(app, "library.selectRow")
        XCTAssertTrue(selectRows.element(boundBy: 1).waitForExistence(timeout: 10),
                      "fewer than two rows to select", file: file, line: line)
        selectRows.element(boundBy: 0).tap()
        selectRows.element(boundBy: 1).tap()
        waitUntil(10, "the count must name exactly the two selected rows", file: file, line: line) {
            selectionCountText(app, 2).exists
        }
        element(app, "library.bulkMove").tap()
        XCTAssertTrue(element(app, "journalPicker.sheet").waitForExistence(timeout: 10),
                      "Move must open the journal picker", file: file, line: line)
    }

    /// Types a name into the New Journal alert and creates it. The field is the only one on
    /// screen; an identifier on an alert's text field does not reach XCUITest.
    private func createJournal(_ app: XCUIApplication, named name: String) {
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the New Journal prompt never appeared")
        field.tap()
        field.typeText(name)
        app.buttons["Create"].firstMatch.tap()
    }

    /// Makes the journal "Green heron 2027" through the sidebar. It opens in its editor.
    private func createDestinationJournal(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 20), "the app never appeared")
        revealSidebar(app)
        let newJournal = app.buttons["sidebar.newJournal"].firstMatch
        XCTAssertTrue(newJournal.waitForExistence(timeout: 15), "the sidebar has no New Journal button")
        newJournal.tap()
        createJournal(app, named: "Green heron 2027")
        XCTAssertTrue(app.textFields["journalEditor.name"].firstMatch.waitForExistence(timeout: 15),
                      "creating from the sidebar did not open the new journal's editor")
    }

    /// One row's Move, from its swipe: the picker opens and the row that was swiped, no
    /// other, takes the chosen journal. All Entries keeps every row in place and captions
    /// each with its journal.
    func testSwipeMoveOpensTheJournalPickerAndMovesThatRow() {
        let app = launchApp()
        createDestinationJournal(app)
        openPlace(app, "sidebar.allEntries")
        let rows = elements(app, "library.entryLink")
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 20),
                      "the marker seed provides three entries; fewer means the seed changed")
        let moved = rows.matching(NSPredicate(format: "label CONTAINS 'Green heron 2027'"))
        XCTAssertEqual(moved.count, 0, "no entry may be in the destination before the move")

        rows.element(boundBy: 0).swipeLeft()
        let move = app.buttons["library.row.moveSwipe"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5), "swipe revealed no Move action")
        move.tap()
        XCTAssertTrue(element(app, "journalPicker.sheet").waitForExistence(timeout: 10),
                      "a row's Move must open the journal picker")
        let destination = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'journalPicker.row.' AND label BEGINSWITH 'Green heron 2027'")).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 10), "the picker does not list the other journal")
        destination.tap()

        waitUntil(20, "the swiped row never took the chosen journal") {
            rows.element(boundBy: 0).exists
                && rows.element(boundBy: 0).label.contains("Green heron 2027")
        }
        XCTAssertEqual(moved.count, 1, "only the swiped row may move")
    }

    /// The seed's entries are unfiled, so the picker's New Journal row files two of them
    /// first; then the same two move from that journal's list to a second journal.
    func testBulkMoveOpensTheJournalPickerAndMovesTheSelection() {
        let app = launchApp()
        createDestinationJournal(app)

        // New Journal from the picker: the two selected entries go into it, the third stays.
        openPlace(app, "sidebar.allEntries")
        XCTAssertTrue(elements(app, "library.entryLink").element(boundBy: 2).waitForExistence(timeout: 20),
                      "the marker seed provides three entries; fewer means the seed changed")
        moveTopTwoRows(app)
        element(app, "journalPicker.new").tap()
        createJournal(app, named: "Blue rabbit 2027")
        waitUntil(20, "a finished move must leave select mode") {
            !self.element(app, "library.selectAll").exists
        }

        // From that journal's own list to the other journal.
        let source = journalRow(app, named: "Blue rabbit 2027")
        XCTAssertTrue(source.waitForExistence(timeout: 15), "the picker's New Journal made no journal")
        source.tap()
        let entryLinks = elements(app, "library.entryLink")
        waitUntil(20, "the new journal must hold exactly the two moved entries") { entryLinks.count == 2 }
        moveTopTwoRows(app)
        let destination = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'journalPicker.row.' AND label BEGINSWITH 'Green heron 2027'")).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 10), "the picker does not list the other journal")
        destination.tap()

        waitUntil(20, "a finished move must leave select mode") {
            !self.element(app, "library.selectAll").exists
        }
        XCTAssertTrue(element(app, "library.empty").waitForExistence(timeout: 20),
                      "both rows must leave the journal they moved out of")

        let target = journalRow(app, named: "Green heron 2027")
        XCTAssertTrue(target.waitForExistence(timeout: 15))
        target.tap()
        waitUntil(20, "both entries must be in the journal they moved to") { entryLinks.count == 2 }
    }
}
