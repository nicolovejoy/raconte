import XCTest

/// A trashed entry opens from the Trash read-only: it can be read, played and copied from,
/// and nothing on its screen changes it.
final class TrashedEntryUITests: XCTestCase {

    private var testID = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        testID = UUID().uuidString
    }

    private func launchApp(seed: String = "RACONTE_UITEST_SEED_MARKER_ENTRY") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RACONTE_UITEST_ID"] = testID
        app.launchEnvironment[seed] = "1"
        app.launch()
        return app
    }

    private func elements(_ app: XCUIApplication, _ identifier: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: identifier)
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        elements(app, identifier).firstMatch
    }

    private func openFirstEntry(_ app: XCUIApplication) {
        openPlace(app, "sidebar.allEntries")
        let entry = element(app, "library.entryLink")
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "no entries in the seed")
        entry.tap()
        XCTAssertTrue(app.buttons["detail.moreButton"].waitForExistence(timeout: 10),
                      "the entry screen never appeared")
    }

    private func goBack(_ app: XCUIApplication) {
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// Swipes the top row of All Entries into the Trash.
    private func trashFirstEntry(_ app: XCUIApplication) {
        openPlace(app, "sidebar.allEntries")
        let entry = element(app, "library.entryLink")
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "no entries in the seed")
        entry.swipeLeft()
        let trash = app.buttons["library.row.trashSwipe"].firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 5), "swipe revealed no Trash action")
        trash.tap()
        XCTAssertTrue(element(app, "library.row.lingering").waitForExistence(timeout: 5),
                      "the swiped row never started lingering")
    }

    private func openTrashedEntry(_ app: XCUIApplication) {
        openPlace(app, "sidebar.trash")
        let open = app.buttons["trash.row.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the Trash row's text is not a button")
        XCTAssertTrue(element(app, "trash.row.date").exists, "the row's date is no longer addressable")
        XCTAssertTrue(element(app, "trash.row.remaining").exists,
                      "the row's countdown is no longer addressable")
        open.tap()
        XCTAssertTrue(app.buttons["detail.moreButton"].waitForExistence(timeout: 10),
                      "tapping a Trash row did not open its entry")
    }

    func testATrashedEntryOpensReadOnly() {
        let app = launchApp()
        trashFirstEntry(app)
        openTrashedEntry(app)

        let notice = app.staticTexts["detail.trashedNotice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "no notice on a trashed entry")
        XCTAssertEqual(notice.label, "In the Trash. Restore it to make changes.")
        XCTAssertFalse(app.buttons["detail.toolbarEdit"].exists, "a trashed entry offers the pencil")
        XCTAssertFalse(app.buttons["detail.journalUnfiled"].exists,
                       "a trashed entry can be filed from its journal line")
        XCTAssertNotNil(entryTranscriptText(app), "the entry's words are not shown")

        app.buttons["detail.moreButton"].tap()
        XCTAssertTrue(app.buttons["detail.copyTranscriptButton"].waitForExistence(timeout: 10),
                      "the sheet must still offer Copy transcript")
        XCTAssertTrue(app.buttons["detail.infoSheet.done"].exists,
                      "a read-only sheet must still close with Done")
        for identifier in ["detail.editButton", "detail.journalPicker", "detail.backdateButton",
                           "entryDetail.images.captureButton", "detail.revisionHistoryButton",
                           "detail.trashButton"] {
            XCTAssertFalse(element(app, identifier).exists, "a trashed entry offers \(identifier)")
        }
    }

    func testBackFromATrashedEntryReturnsToTheTrash() {
        let app = launchApp()
        trashFirstEntry(app)
        openPlace(app, "sidebar.trash")
        let remaining = elements(app, "trash.row.remaining")
        XCTAssertTrue(remaining.firstMatch.waitForExistence(timeout: 10))
        let countBefore = remaining.count

        openTrashedEntry(app)
        goBack(app)

        XCTAssertTrue(element(app, "trash.list").waitForExistence(timeout: 10),
                      "back did not return to the Trash")
        XCTAssertEqual(remaining.count, countBefore)
    }

    /// A tap on a lingering row is its Undo, so the trashed entry is opened from the Trash
    /// and restored there.
    func testReadOnlyFollowsTheTrashedFlag() {
        let app = launchApp()
        trashFirstEntry(app)
        openTrashedEntry(app)
        XCTAssertTrue(app.staticTexts["detail.trashedNotice"].waitForExistence(timeout: 10))
        goBack(app)

        let restore = app.buttons["trash.row.restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        restore.tap()
        XCTAssertTrue(element(app, "trash.empty").waitForExistence(timeout: 10),
                      "Restore did not empty the Trash")
        XCTAssertFalse(app.buttons["detail.moreButton"].exists,
                       "Restore also opened the entry")

        openFirstEntry(app)
        XCTAssertTrue(app.buttons["detail.toolbarEdit"].waitForExistence(timeout: 10),
                      "a restored entry has no pencil")
        XCTAssertFalse(app.staticTexts["detail.trashedNotice"].exists,
                       "a restored entry still says it is in the Trash")
    }

    /// The entry screen's other ways to change an entry: the date in the title and the
    /// photo viewer.
    func testATrashedEntrysDateAndPhotosCannotBeChanged() {
        let app = launchApp(seed: "RACONTE_UITEST_SEED_IMAGE_ENTRY")
        openFirstEntry(app)
        app.buttons["detail.moreButton"].tap()
        let backdate = app.buttons["detail.backdateButton"]
        XCTAssertTrue(backdate.waitForExistence(timeout: 10))
        backdate.tap()
        let save = app.buttons["detail.backdateSave"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "the backdate sheet never opened")
        save.tap()
        XCTAssertTrue(app.buttons["detail.originalDate"].waitForExistence(timeout: 10),
                      "a backdated entry's title must be a button while it can be edited")
        goBack(app)

        trashFirstEntry(app)
        openTrashedEntry(app)
        XCTAssertTrue(app.staticTexts["detail.trashedNotice"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["detail.originalDate"].exists,
                       "a trashed entry's date can be changed from the title")
        XCTAssertFalse(app.buttons["detail.writeInvite.button"].exists,
                       "a trashed entry offers Write")

        let thumbnail = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'entryDetail.images.thumbnail.'"))
            .firstMatch
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 10), "the photo is not shown")
        thumbnail.tap()
        XCTAssertTrue(app.buttons["entryDetail.images.viewer.done"].waitForExistence(timeout: 10),
                      "the photo viewer did not open")
        XCTAssertFalse(app.buttons["entryDetail.images.remove"].exists, "the viewer offers Remove")
        XCTAssertFalse(app.buttons["entryDetail.images.crop"].exists, "the viewer offers Crop")
    }
}
