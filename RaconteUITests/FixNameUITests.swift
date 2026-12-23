import XCTest

/// Fix a Name end to end: opened from Search with the typed misspelling filled in, previewed,
/// replaced, and the new spelling both findable and in the entry.
///
/// The entries come from `UITestReplaceSeed` (`RACONTE_UITEST_SEED_REPLACE_ENTRIES`): two
/// unfiled captures reading "Elen came by. Elen stayed." and "A note for Elen.".
final class FixNameUITests: XCTestCase {

    /// `UITestReplaceSeed.firstCaptureID` (Raconte/Capture/Debug/UITestSupport.swift). The UI
    /// test target cannot import the app target, so the literal is copied.
    private let firstCaptureID = "01KYX77KK5QM15915EZBVXTQZH"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RACONTE_UITEST_ID"] = UUID().uuidString
        app.launchEnvironment["RACONTE_UITEST_SEED_REPLACE_ENTRIES"] = "1"
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func pickAllJournals(_ app: XCUIApplication) {
        let chip = app.buttons["search.chip.journal"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "no journal chip")
        chip.tap()
        let all = app.buttons["search.chip.journal.all"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 15), "the journal chip's menu lacks All journals")
        all.tap()
    }

    /// Types into Search, then opens the sheet over it.
    private func openFixName(_ app: XCUIApplication, searching text: String) {
        openPlace(app, "sidebar.search")
        pickAllJournals(app)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the Search place has no search field")
        field.tap()
        field.typeText(text)
        let open = app.buttons["search.fixName"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15), "Search has no Fix a Name button")
        open.tap()
        let wrong = app.textFields["fixName.wrong"].firstMatch
        XCTAssertTrue(wrong.waitForExistence(timeout: 15), "the sheet never opened")
        XCTAssertEqual(wrong.value as? String, text, "the searched word is not filled in")
    }

    private func typeRightAndPreview(_ app: XCUIApplication, _ text: String) {
        let right = app.textFields["fixName.right"].firstMatch
        right.tap()
        right.typeText(text)
        app.buttons["fixName.preview"].firstMatch.tap()
    }

    func testFixANameEverywhere() {
        let app = launchApp()
        openFixName(app, searching: "Elen")
        typeRightAndPreview(app, "Ellen")

        let headline = app.staticTexts["fixName.headline"].firstMatch
        XCTAssertTrue(headline.waitForExistence(timeout: 15), "no preview")
        XCTAssertEqual(headline.label, "3 places in 2 entries")
        let replace = app.buttons["fixName.replace"].firstMatch
        XCTAssertTrue(replace.waitForExistence(timeout: 15), "no Replace button")
        XCTAssertEqual(replace.label, "Replace 3")
        replace.tap()

        let summary = element(app, "fixName.summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 15), "no summary after Replace")
        XCTAssertTrue(summary.label.contains("Replaced 3 in 2 entries"), "summary reads: \(summary.label)")
        app.buttons["fixName.close"].firstMatch.tap()

        // With no visit to the library in between, the new spelling is findable: the replace
        // refreshed the index itself. One more "l" is not typed into the middle of the old
        // query; the field is cleared first.
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "not back on Search")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "Ellen")
        let result = app.buttons["search.result.\(firstCaptureID)"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15), "searching the new spelling does not find the entry")
        result.tap()
        let deadline = Date().addingTimeInterval(15)
        while entryTranscriptText(app) == nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let transcript = entryTranscriptText(app)
        XCTAssertNotNil(transcript, "the entry's transcript never rendered")
        XCTAssertTrue(transcript?.contains("Ellen came by. Ellen stayed.") == true,
                      "the entry does not carry the new spelling: \(transcript ?? "nil")")
    }

    func testNothingToChangeSaysSo() {
        let app = launchApp()
        openFixName(app, searching: "Zebrafish")
        typeRightAndPreview(app, "Zebra")

        let headline = app.staticTexts["fixName.headline"].firstMatch
        XCTAssertTrue(headline.waitForExistence(timeout: 15), "the preview said nothing")
        XCTAssertEqual(headline.label, "Nothing to change")
        XCTAssertFalse(app.buttons["fixName.replace"].exists)
    }
}
