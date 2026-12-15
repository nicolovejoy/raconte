import XCTest

/// Find and Replace end to end: reached from Search, previewed, one hit unticked, replaced,
/// the edit visible in the entry, and the remembered correction offered on the way back in.
///
/// The entries come from `UITestReplaceSeed` (`RACONTE_UITEST_SEED_REPLACE_ENTRIES`): two
/// unfiled captures reading "Elen came by. Elen stayed." and "A note for Elen.".
final class FindReplaceUITests: XCTestCase {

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

    private func elements(_ app: XCUIApplication, prefix: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }

    /// Swipes up until `target` is on screen, to a bound; swipes past the end are no-ops.
    private func reveal(_ app: XCUIApplication, _ target: XCUIElement,
                        file: StaticString = #filePath, line: UInt = #line) {
        var swipes = 0
        while !(target.exists && target.isHittable) && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(target.waitForExistence(timeout: 5), "never scrolled to \(target)", file: file, line: line)
    }

    private func openFindReplace(_ app: XCUIApplication) {
        openPlace(app, "sidebar.search")
        let row = element(app, "search.replace")
        XCTAssertTrue(row.waitForExistence(timeout: 15), "Search has no Find and Replace row")
        row.tap()
    }

    /// Back to Search, closing its field if it came back active: Search arrival asks for focus,
    /// and a field active on return hides the navigation bar, and with it the way back to the
    /// sidebar that `openPlace` takes.
    private func backToSearch(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 15), "Find and Replace has no back button")
        back.tap()
        let close = app.buttons["close"].firstMatch
        if close.waitForExistence(timeout: 5) { close.tap() }
    }

    private func type(_ app: XCUIApplication, _ text: String, into identifier: String) {
        let field = app.textFields[identifier].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "no \(identifier) field")
        field.tap()
        field.typeText(text)
    }

    private func tapPreview(_ app: XCUIApplication) {
        let preview = app.buttons["replace.previewButton"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 15), "no Preview button")
        preview.tap()
    }

    /// Straight back on Search, with no visit to the library in between, the replacement is
    /// findable: the replace refreshed the search index itself. The chip starts on the current
    /// journal and the seeded entries are unfiled, so All journals is picked first, as
    /// `SearchUITests` does. The field is closed again afterwards, since an active field hides
    /// the navigation bar `openPlace` needs.
    private func searchFindsTheReplacement(_ app: XCUIApplication) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the Search place has no search field")
        let chip = app.buttons["search.chip.journal"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "no journal chip")
        chip.tap()
        let all = app.buttons["search.chip.journal.all"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 15), "the journal chip's menu lacks All journals")
        all.tap()

        field.tap()
        field.typeText("Ellen")
        let result = app.buttons["search.result.\(firstCaptureID)"]
        XCTAssertTrue(result.waitForExistence(timeout: 15),
                      "searching the replacement does not find the replaced entry")

        let close = app.buttons["close"].firstMatch
        if close.waitForExistence(timeout: 5) { close.tap() }
    }

    func testPreviewUntickReplaceAndRemember() {
        let app = launchApp()
        openFindReplace(app)
        type(app, "Elen", into: "replace.find")
        type(app, "Ellen", into: "replace.with")
        tapPreview(app)

        let hits = elements(app, prefix: "replace.hit.")
        let firstHit = app.switches["replace.hit.\(firstCaptureID).0"].firstMatch
        XCTAssertTrue(firstHit.waitForExistence(timeout: 15), "the preview listed no hits")
        XCTAssertEqual(hits.count, 3, "expected three hits across the two entries")

        let apply = app.buttons["replace.apply"].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout: 15), "no Replace button under the preview")
        XCTAssertEqual(apply.label, "Replace 3 in 2 entries")

        // Near the trailing edge: a centre tap lands on the row's label and never flips it.
        firstHit.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()

        reveal(app, apply)
        XCTAssertEqual(apply.label, "Replace 2 in 2 entries")
        apply.tap()

        let summary = element(app, "replace.summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 15), "no summary after Replace")
        XCTAssertTrue(summary.label.contains("Replaced 2 in 2 entries"), "summary reads: \(summary.label)")

        backToSearch(app)
        searchFindsTheReplacement(app)
        openPlace(app, "sidebar.allEntries")
        let row = app.descendants(matching: .any).matching(identifier: "library.entryLink")
            .matching(NSPredicate(format: "label CONTAINS 'came by'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the first entry is not in the library")
        row.tap()
        let transcript = app.staticTexts["detail.transcript.text"].firstMatch
        XCTAssertTrue(transcript.waitForExistence(timeout: 15), "the entry's transcript never rendered")
        XCTAssertTrue(transcript.label.contains("Elen came by. Ellen stayed."),
                      "the entry does not carry the replacement: \(transcript.label)")

        openPlace(app, "sidebar.search")
        let pending = app.staticTexts["search.replace.pending"].firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 15), "the Find and Replace row shows nothing to review")
        XCTAssertEqual(pending.label, "1 to review")
        element(app, "search.replace").tap()
        let corrections = elements(app, prefix: "replace.correction.")
        XCTAssertTrue(corrections.firstMatch.waitForExistence(timeout: 15), "no remembered correction")
        XCTAssertEqual(corrections.count, 1)
    }

    func testNoMatchesSaysSo() {
        let app = launchApp()
        openFindReplace(app)
        type(app, "Zebrafish", into: "replace.find")
        tapPreview(app)

        let result = app.staticTexts["replace.preview"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15), "the preview said nothing")
        XCTAssertEqual(result.label, "No matches")
    }
}
