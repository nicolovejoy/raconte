import XCTest

/// T7 Task 4.6 — the editor, end to end on a simulator: open an entry, edit its transcript,
/// press Done, and see the detail screen showing what was typed.
///
/// The entry comes from `UITestEntrySeed` (`RACONTE_UITEST_SEED_ENTRY`) rather than from a
/// synthetic recording: the harness installs `NoOpPCMSink` as the tee branch, so nothing is
/// ever transcribed under UI test and a recorded entry has no chain to edit at all.
final class TranscriptEditorUITests: XCTestCase {

    private var testID: String!

    override func setUpWithError() throws {
        continueAfterFailure = false
        testID = UUID().uuidString
    }

    private func launchApp(seedEntry: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RACONTE_UITEST_ID"] = testID
        if seedEntry {
            app.launchEnvironment["RACONTE_UITEST_SEED_ENTRY"] = "1"
        }
        app.launch()
        return app
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    /// New Entry is a menu: pick one of its items once it has opened.
    private func chooseFromNewEntry(_ app: XCUIApplication, _ identifier: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let item = app.buttons[identifier].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "the New Entry menu has no \(identifier)",
                      file: file, line: line)
        press(item)
    }

    private func waitUntil(_ timeout: TimeInterval = 20, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line,
                           _ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() {
            if Date() > deadline { XCTFail(message, file: file, line: line); return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
    }

    /// Review finding 2, view side: the editor is a pushed destination, so system Back is
    /// always available — and it used to take neither the flush nor the close path. Typing and
    /// then backing out inside the 2 s debounce window dropped the keystrokes entirely and
    /// re-rendered the pre-edit transcript. Only reachable from a UI test: nothing in
    /// `RaconteTests` can press a navigation bar's Back button.
    func testBackingOutOfTheEditorKeepsTheEditAndShowsItOnTheDetailScreen() throws {
        let app = launchApp()
        openSeededEntry(app)

        let edit = openEditRow(app)
        press(edit)

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "editor never appeared")
        waitUntil(15, "editor never loaded the current text") {
            textView.value as? String == "the machine heard these words"
        }
        press(textView)
        textView.typeText(" — kept on the way out")

        // Straight out via Back, well inside the 2 s window, with no Done anywhere.
        let back = app.navigationBars["Edit entry"].buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 10), "no Back button on the editor")
        press(back)

        waitUntil(25, "backing out dropped the edit") {
            entryTranscriptText(app)?.contains("kept on the way out") == true
        }
    }

    /// The editor takes the keyboard by itself: typing straight after it opens, with no tap
    /// in the text, lands in the text.
    func testTheEditorOpensWithTheCaretInTheText() throws {
        let app = launchApp()
        openSeededEntry(app)

        let edit = app.buttons["detail.toolbarEdit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 15), "no Edit button on the entry screen")
        press(edit)

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "editor never appeared")
        waitUntil(15, "editor never loaded the current text") {
            textView.value as? String == "the machine heard these words"
        }
        app.typeText(" caret")
        waitUntil(10, "typing without a tap never reached the text") {
            (textView.value as? String)?.contains("caret") == true
        }
    }

    /// Typed entries: New Entry > Write opens the editor with the prompt showing and the caret in the
    /// text; type, Done. The entry screen shows the words and does not offer Write, and the
    /// library row says the entry was typed. Launched without the seed so the only row is
    /// the new entry.
    func testTypingIntoANewEntryMakesItsWords() throws {
        let app = launchApp(seedEntry: false)
        openPlace(app, "sidebar.allEntries")

        let newEntry = app.buttons["library.newEntry"].firstMatch
        XCTAssertTrue(newEntry.waitForExistence(timeout: 15), "no New Entry button")
        press(newEntry)
        chooseFromNewEntry(app, "library.newEntry.write")

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "New Entry did not open the editor")
        XCTAssertTrue(app.staticTexts["editor.startPrompt"].firstMatch.waitForExistence(timeout: 15),
                      "the new entry's editor shows no Start typing prompt")
        // No tap in the text: the caret is already there.
        app.typeText("First line")

        let done = app.buttons["editor.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done button")
        press(done)

        waitUntil(25, "the entry screen never showed the typed words") {
            entryTranscriptText(app)?.contains("First line") == true
        }
        XCTAssertFalse(app.buttons["detail.writeInvite.button"].firstMatch.exists,
                       "Write still offered on an entry that has words")

        openPlace(app, "sidebar.allEntries")
        // Not a direct `library.row.origin` query: `library.entryLink` is a NavigationLink,
        // which merges its row's texts into one element, so read its label instead.
        let row = app.descendants(matching: .any).matching(identifier: "library.entryLink").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the new entry never appeared in the library")
        waitUntil(15, "the row does not say Typed: \(row.label)") {
            row.label.contains("Typed")
        }
    }

    /// An empty editor says "Start typing"; the first character takes the prompt away.
    func testAnEmptyEditorShowsStartTypingUntilTheFirstCharacter() throws {
        let app = launchApp(seedEntry: false)
        openPlace(app, "sidebar.allEntries")

        let newEntry = app.buttons["library.newEntry"].firstMatch
        XCTAssertTrue(newEntry.waitForExistence(timeout: 15), "no New Entry button")
        press(newEntry)
        chooseFromNewEntry(app, "library.newEntry.write")

        let prompt = app.staticTexts["editor.startPrompt"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 15), "an empty editor shows no prompt")
        XCTAssertEqual(prompt.label, "Start typing")

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "editor never appeared")
        textView.typeText("a")
        waitUntil(10, "the prompt stayed after the first character") {
            !prompt.exists
        }
    }

    /// New Entry, then Done with nothing typed: no entry is left behind, in the library or
    /// in the Trash, and the owner is back on the list.
    func testLeavingANewEntryEmptyKeepsNothing() throws {
        let app = launchApp(seedEntry: false)
        openPlace(app, "sidebar.allEntries")

        let newEntry = app.buttons["library.newEntry"].firstMatch
        XCTAssertTrue(newEntry.waitForExistence(timeout: 15), "no New Entry button")
        press(newEntry)
        chooseFromNewEntry(app, "library.newEntry.write")

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "New Entry did not open the editor")
        let done = app.buttons["editor.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done button")
        press(done)

        waitUntil(25, "an empty Done did not land back on the list") {
            newEntry.exists && newEntry.isHittable
        }
        let rows = app.descendants(matching: .any).matching(identifier: "library.entryLink")
        waitUntil(20, "the untouched entry is still listed (\(rows.count) rows)") {
            rows.count == 0
        }
        XCTAssertFalse(app.descendants(matching: .any)
                        .matching(identifier: "entry.unavailable").firstMatch.exists,
                       "the owner was left on the gone-entry page")

        openPlace(app, "sidebar.trash")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "trash.empty")
                        .firstMatch.waitForExistence(timeout: 20),
                      "the Trash is not empty after an untouched entry was left")
        XCTAssertEqual(app.staticTexts.matching(identifier: "trash.row.remaining").count, 0,
                       "the untouched entry went to the Trash")
    }

    /// An entry that already has words is never discarded, even when an edit empties it:
    /// only an entry New Entry just made, with nothing in it, is thrown away.
    func testAnExistingEmptyEntrySurvivesAnEmptyEdit() throws {
        let app = launchApp(seedEntry: false)
        openPlace(app, "sidebar.allEntries")

        let newEntry = app.buttons["library.newEntry"].firstMatch
        XCTAssertTrue(newEntry.waitForExistence(timeout: 15), "no New Entry button")
        press(newEntry)
        chooseFromNewEntry(app, "library.newEntry.write")

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "New Entry did not open the editor")
        app.typeText("x")
        waitUntil(10, "the typed character never reached the text") {
            textView.value as? String == "x"
        }
        let done = app.buttons["editor.done"].firstMatch
        press(done)
        waitUntil(25, "the entry screen never showed the typed word") {
            entryTranscriptText(app)?.contains("x") == true
        }

        let edit = app.buttons["detail.toolbarEdit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 15), "no Edit button on the entry screen")
        press(edit)
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "editor never reopened")
        waitUntil(15, "the editor never loaded the entry's word") {
            textView.value as? String == "x"
        }
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        waitUntil(10, "the text never emptied") {
            app.staticTexts["editor.startPrompt"].firstMatch.exists
        }
        let doneAgain = app.buttons["editor.done"].firstMatch
        XCTAssertTrue(doneAgain.waitForExistence(timeout: 10), "no Done button")
        press(doneAgain)

        let more = app.buttons["detail.moreButton"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 20), "the entry screen did not come back")
        // Still there a moment later: a discard would pop the screen after the save.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertTrue(more.exists, "the entry screen was dismissed after an empty edit")

        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), "no way back from the entry screen")
        press(back)
        openPlace(app, "sidebar.allEntries")
        let rows = app.descendants(matching: .any).matching(identifier: "library.entryLink")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20), "the entry was discarded")
        XCTAssertEqual(rows.count, 1)
    }

    private func openSeededEntry(_ app: XCUIApplication) {
        openPlace(app, "sidebar.allEntries")
        let row = app.descendants(matching: .any).matching(identifier: "library.entryLink").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "seeded entry never appeared")
        press(row)
    }

    /// Task 6 (#55): "Edit transcript" moved from an in-body button to a row in the `⋯`
    /// info sheet — open the sheet first, then hand back its edit row.
    private func openEditRow(_ app: XCUIApplication) -> XCUIElement {
        let more = app.buttons["detail.moreButton"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "`⋯` toolbar button missing on detail")
        press(more)
        let edit = app.buttons["detail.editButton"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "Edit transcript row missing from the info sheet")
        return edit
    }

    func testEditTranscriptThenDoneShowsTheEditedTextOnTheDetailScreen() throws {
        let app = launchApp()
        openSeededEntry(app)

        let transcript = app.staticTexts["detail.transcript.text"].firstMatch
        XCTAssertTrue(transcript.waitForExistence(timeout: 15), "transcript never rendered")
        XCTAssertTrue(transcript.label.contains("the machine heard these words"),
                      "unexpected seeded transcript: \(transcript.label)")
        // #194: the match bar belongs to an entry opened from Search. Its cursor is built in
        // the same turn as the prose, so once the prose is up the bar would be too.
        XCTAssertFalse(app.staticTexts["detail.search.count"].exists,
                       "an entry opened from the Library shows a match bar")

        let edit = openEditRow(app)
        press(edit)

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "editor never appeared")
        waitUntil(15, "editor never loaded the current text") {
            textView.value as? String == "the machine heard these words"
        }

        press(textView)
        textView.typeText(" — and I corrected them")

        let done = app.buttons["editor.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done button")
        press(done)

        // Back on the detail screen, showing what was typed. The Done path awaits the write
        // before dismissing, so the text is on disk by the time this can pass.
        waitUntil(25, "the detail screen never showed the edited text") {
            entryTranscriptText(app)?.contains("and I corrected them") == true
        }
    }

    /// Find: the toolbar's Find button opens the system find bar over the text view. The bar's
    /// own search field is what is asserted, not anything that exists before the press, and
    /// typing into it must leave the editor's text alone.
    func testFindButtonOpensTheFindBarOverTheText() throws {
        let app = launchApp()
        openSeededEntry(app)
        press(openEditRow(app))

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "editor never appeared")
        waitUntil(15, "editor never loaded the current text") {
            textView.value as? String == "the machine heard these words"
        }

        let find = app.buttons["editor.find"].firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 10), "no Find button")
        press(find)

        // UIKit's own find-bar identifier, found in `app.debugDescription`; an OS update may change it.
        let field = app.searchFields["find.searchField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the find bar never appeared")
        press(field)
        field.typeText("heard")

        XCTAssertEqual(textView.value as? String, "the machine heard these words",
                       "typing in the find bar changed the text")
    }

    /// Journal and date in the editor: changing the date through the editor's own sheet writes
    /// the new date at once, and the words typed before that are still in the editor
    /// afterwards, still to be carried to the entry screen on Done. The ` EXTRA` assertion
    /// does not tell `refreshItem` from `refresh` (a draft seconds old is never stale, so
    /// either one would keep the text); the date button's label changing is what proves the
    /// write.
    func testChangingTheDateInTheEditorKeepsTheTypedText() throws {
        let app = launchApp()
        openSeededEntry(app)
        press(openEditRow(app))

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "editor never appeared")
        waitUntil(15, "editor never loaded the current text") {
            textView.value as? String == "the machine heard these words"
        }
        // Low in the text view, below the one line of text, so the cursor lands at the end.
        let belowTheText = textView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
        #if os(macOS)
        belowTheText.click()
        #else
        belowTheText.tap()
        #endif
        textView.typeText(" EXTRA")

        let date = app.buttons["editor.date"].firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 10), "no date button in the editor")
        let dateBefore = date.label
        press(date)

        let year = app.segmentedControls["editor.backdatePrecision"].buttons["Year"].firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 10), "the backdate sheet never opened")
        press(year)
        let save = app.buttons["editor.backdateSave"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10), "no Save on the backdate sheet")
        press(save)

        waitUntil(15, "the date button never showed the new date (was \(dateBefore))") {
            date.exists && date.label != dateBefore
        }
        XCTAssertTrue(textView.exists, "the editor left the screen")
        XCTAssertTrue((textView.value as? String)?.hasSuffix(" EXTRA") == true,
                      "the typed text changed: \(String(describing: textView.value))")

        let done = app.buttons["editor.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done button")
        press(done)
        waitUntil(25, "the entry screen never showed the typed text") {
            entryTranscriptText(app)?.contains("EXTRA") == true
        }
    }

    /// The seed's entry starts unfiled. The journal button names that, opens the picker, and
    /// dismissing the picker leaves the editor and its text where they were.
    func testTheEditorShowsTheJournalAndOpensThePicker() throws {
        let app = launchApp()
        openSeededEntry(app)
        press(openEditRow(app))

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "editor never appeared")
        waitUntil(15, "editor never loaded the current text") {
            textView.value as? String == "the machine heard these words"
        }

        let journal = app.buttons["editor.journal"].firstMatch
        XCTAssertTrue(journal.waitForExistence(timeout: 10), "no journal button in the editor")
        XCTAssertEqual(journal.label, "Unfiled")
        press(journal)

        let picker = app.descendants(matching: .any).matching(identifier: "journalPicker.sheet").firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "the journal picker never opened")
        // Retries: a single drag sometimes lands while the sheet is still settling and does not dismiss it.
        let bar = app.navigationBars["Choose Journal"].firstMatch
        for _ in 0..<4 where picker.exists {
            let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 400)))
            if picker.waitForNonExistence(timeout: 3) { break }
        }
        XCTAssertTrue(picker.waitForNonExistence(timeout: 10), "the journal picker never closed")

        XCTAssertTrue(textView.exists, "the editor left the screen")
        XCTAssertEqual(textView.value as? String, "the machine heard these words")
    }
}
