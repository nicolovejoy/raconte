import XCTest

/// Home (#108): the bookshelf landing, reachable via the sidebar this task — the
/// launch place itself does not change until Task 3.
final class HomeUITests: XCTestCase {

    private var testID: String!

    override func setUpWithError() throws {
        continueAfterFailure = false
        testID = UUID().uuidString
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RACONTE_UITEST_ID"] = testID
        app.launch()
        return app
    }

    func testHomeShowsShelfAndNavigatesToJournal() {
        let app = launchApp()
        openPlace(app, "sidebar.home")
        XCTAssertTrue(app.buttons["home.newEntry"].firstMatch.waitForExistence(timeout: 15),
                      "Home never rendered")
        // The default minted journal shows as a face-out cover.
        let cover = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.cover.'"))
            .firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 15), "no face-out cover on Home")
        cover.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["home.newEntry"].firstMatch.exists,
                       "tapping a cover did not leave Home")
    }

    /// Speak lands on the capture screen already recording: the primary control reads "Stop".
    func testSpeakFromHomeGoesToCapture() {
        let app = launchApp()
        openPlace(app, "sidebar.home")
        chooseFromNewEntry(app, "home.newEntry.speak")
        let primary = app.buttons["capture.record"].firstMatch
        XCTAssertTrue(primary.waitForExistence(timeout: 15),
                      "Speak did not land on the capture screen")
        waitUntil(10, "Speak reached capture but did not start recording") {
            primary.label == "Stop"
        }
    }

    /// Home is not a journal, so an entry written there goes into the last-used one.
    func testWriteFromHomeFilesIntoTheLastUsedJournal() {
        let app = launchApp()
        let journal = firstJournalRow(app)
        XCTAssertTrue(journal.waitForExistence(timeout: 15), "no journal in the sidebar")
        let journalName = journal.label

        openPlace(app, "sidebar.home")
        write("from home", from: "home.newEntry.write", in: app)

        XCTAssertFalse(app.buttons["detail.journalUnfiled"].firstMatch.exists,
                       "an entry written from Home reads Unfiled")
        let journalLink = app.buttons["detail.journalLink"].firstMatch
        XCTAssertTrue(journalLink.waitForExistence(timeout: 10), "the entry names no journal")
        XCTAssertEqual(journalLink.label, "In \(journalName)")

        revealSidebar(app)
        let row = journalRow(app, named: journalName)
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the journal left the sidebar")
        row.tap()
        XCTAssertTrue(app.navigationBars[journalName].firstMatch.waitForExistence(timeout: 15),
                      "the journal's list never opened")
        XCTAssertTrue(entryRows(app).firstMatch.waitForExistence(timeout: 15),
                      "the journal does not list the entry written from Home")
    }

    /// Write, then back out with nothing typed: the blank entry is thrown away. One kept entry
    /// is made first, so the list has a row that shows it has loaded before it is counted.
    func testWriteFromHomeLeavesNothingBehindWhenUntouched() {
        let app = launchApp()
        openPlace(app, "sidebar.allEntries")
        write("kept", from: "library.newEntry.write", in: app)
        openPlace(app, "sidebar.allEntries")
        XCTAssertTrue(entryRows(app).firstMatch.waitForExistence(timeout: 15),
                      "the kept entry never appeared")
        let before = entryRows(app).count

        openPlace(app, "sidebar.home")
        chooseFromNewEntry(app, "home.newEntry.write")
        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "Write did not open the editor")
        app.navigationBars.buttons.firstMatch.tap()
        let plus = app.buttons["home.newEntry"].firstMatch
        waitUntil(25, "leaving the untouched entry did not land back on Home") {
            plus.exists && plus.isHittable
        }

        openPlace(app, "sidebar.allEntries")
        XCTAssertTrue(entryRows(app).firstMatch.waitForExistence(timeout: 15),
                      "the kept entry is gone")
        XCTAssertEqual(entryRows(app).count, before, "the untouched entry is still listed")
    }

    /// Begins an entry with the menu item `identifier`, types `words`, and leaves the editor
    /// for the entry's screen.
    private func write(_ words: String, from identifier: String, in app: XCUIApplication) {
        chooseFromNewEntry(app, identifier)
        XCTAssertTrue(app.textViews["editor.text"].firstMatch.waitForExistence(timeout: 15),
                      "Write did not open the editor")
        app.typeText(words)
        let done = app.buttons["editor.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done button")
        done.tap()
        waitUntil(25, "the entry screen never showed the typed words") {
            entryTranscriptText(app)?.contains(words) == true
        }
    }

    private func entryRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "library.entryLink")
    }

    private func waitUntil(_ timeout: TimeInterval, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line,
                           _ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() {
            if Date() > deadline { XCTFail(message, file: file, line: line); return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
    }
}
