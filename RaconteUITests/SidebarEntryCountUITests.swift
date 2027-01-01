import XCTest

/// #255: a sidebar journal row carries the number of entries filed under it.
final class SidebarEntryCountUITests: XCTestCase {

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

    /// The row says nothing for an empty journal, then "1 entry", then "2 entries" as
    /// entries are written into it. Three different answers on one row, so a fixed
    /// number, or one read once at launch, fails. The count is the row's accessibility
    /// value; its label and identifier are what they were.
    func testAJournalRowCarriesItsEntryCountAndFollowsNewEntries() {
        let app = launchApp()
        let first = firstJournalRow(app)
        XCTAssertTrue(first.waitForExistence(timeout: 30), "no journal in the sidebar")
        let identifier = first.identifier
        let name = first.label
        XCTAssertTrue(identifier.hasPrefix("sidebar.journal."), "not a journal row: \(identifier)")
        XCTAssertFalse(rowsSpeakingACount(app, identifier).firstMatch.exists,
                       "an empty journal's row shows a count: \(describeRow(app, identifier))")

        openPlace(app, identifier)
        write("counted one", in: app)
        revealSidebar(app)
        XCTAssertTrue(row(app, identifier, saying: "1 entry").waitForExistence(timeout: 20),
                      "one entry written, and the row reads: \(describeRow(app, identifier))")

        openPlace(app, identifier)
        write("counted two", in: app)
        revealSidebar(app)
        XCTAssertTrue(row(app, identifier, saying: "2 entries").waitForExistence(timeout: 20),
                      "two entries written, and the row reads: \(describeRow(app, identifier))")
        XCTAssertFalse(row(app, identifier, saying: "1 entry").exists,
                       "the row still says 1 entry: \(describeRow(app, identifier))")

        let named = journalRow(app, named: name)
        XCTAssertTrue(named.waitForExistence(timeout: 10),
                      "the count changed the row's label: \(describeRow(app, identifier))")
        // With entries the label may also carry the journal's date line, so not an equality.
        XCTAssertFalse(named.label.contains("entries"), "the count is in the row's label: \(named.label)")
    }

    private func row(_ app: XCUIApplication, _ identifier: String, saying value: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND value == %@", identifier, value))
            .firstMatch
    }

    private func rowsSpeakingACount(_ app: XCUIApplication, _ identifier: String) -> XCUIElementQuery {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND value CONTAINS 'entr'", identifier))
    }

    /// Every element carrying the row's identifier, with its label and value, for a
    /// failure message.
    private func describeRow(_ app: XCUIApplication, _ identifier: String) -> String {
        let elements = app.descendants(matching: .any).matching(identifier: identifier)
            .allElementsBoundByIndex
        if elements.isEmpty { return "no element identified \(identifier)" }
        return elements.map { "[\($0.elementType.rawValue) label '\($0.label)' value '\(String(describing: $0.value))']" }
            .joined(separator: " ")
    }

    private func write(_ words: String, in app: XCUIApplication) {
        chooseFromNewEntry(app, "library.newEntry.write")
        XCTAssertTrue(app.textViews["editor.text"].firstMatch.waitForExistence(timeout: 15),
                      "Write did not open the editor")
        app.typeText(words)
        let done = app.buttons["editor.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done button")
        done.tap()
        let deadline = Date().addingTimeInterval(25)
        while entryTranscriptText(app)?.contains(words) != true {
            if Date() > deadline { XCTFail("the entry screen never showed '\(words)'"); return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
    }
}
