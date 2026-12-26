import XCTest

/// Image capture plan Task 7, end to end on a simulator: blank-entry creation, the
/// real image-capture picker sheet presenting, and the library row's leading
/// thumbnail appearing/disappearing as an image is added and removed.
///
/// No existing `LibraryUITests`/`EntryDetailUITests` class exists in this suite
/// (checked before adding this file — `JournalEditorUITests`, `NavigationUITests`,
/// `CaptureUITests`/`CaptureControlsUITests`, `TranscriptEditorUITests` are the only
/// classes, none of them library/entry-detail homed), so this is a new file rather than an addition to one of those.
///
/// The thumbnail-appears/removal-round-trip cases use `UITestImageSeed`
/// (`RACONTE_UITEST_SEED_IMAGE_ENTRY`) rather than actually driving the real
/// `PhotosPicker` to add an image — XCUITest cannot pick a real photo from a
/// simulator's (empty) Photos library, the same limitation
/// `JournalEditorUITests.testAddingACoverOpensTheRealPickerSheet` documents for the
/// journal cover picker. `testCapturingAnImageOpensTheRealPickerSheet` below follows
/// that exact precedent instead: it proves the real `ImageCapturePickerSheet`
/// presents and is dismissible, without trying to complete a pick.
///
/// #121 (crop + rotate): the tests drive the framing screen from the viewer's Crop button, not
/// from a fresh pick, because a `PhotosPicker` pick cannot complete in the simulator; the viewer
/// presents the same `ImageFramingView` the pick path does.
final class ImageCaptureUITests: XCTestCase {

    private var testID = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        testID = UUID().uuidString
    }

    private func launchApp(seedImageEntry: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RACONTE_UITEST_ID"] = testID
        if seedImageEntry {
            app.launchEnvironment["RACONTE_UITEST_SEED_IMAGE_ENTRY"] = "1"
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

    private func waitUntil(_ timeout: TimeInterval = 20, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line,
                           _ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() {
            if Date() > deadline { XCTFail(message, file: file, line: line); return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
    }

    // MARK: - New Entry

    /// The + is a menu: Write above Photo.
    func testTheNewEntryMenuOffersWriteThenPhoto() {
        let app = launchApp()
        openPlace(app, "sidebar.allEntries")

        let newEntry = app.buttons["library.newEntry"].firstMatch
        XCTAssertTrue(newEntry.waitForExistence(timeout: 15), "the library screen offers no New Entry")
        press(newEntry)

        let write = app.buttons["library.newEntry.write"].firstMatch
        let photo = app.buttons["library.newEntry.photo"].firstMatch
        XCTAssertTrue(write.waitForExistence(timeout: 10), "the New Entry menu offers no Write")
        XCTAssertTrue(photo.waitForExistence(timeout: 10), "the New Entry menu offers no Photo")
        XCTAssertLessThan(write.frame.midY, photo.frame.midY, "Write must come above Photo")
    }

    /// New Entry > Photo makes an entry and opens the image picker over its screen. Leaving
    /// the picker with no photo keeps nothing: the owner is back on an empty list.
    func testNewPhotoEntryOpensThePickerAndCancellingKeepsNothing() {
        let app = launchApp()
        openPlace(app, "sidebar.allEntries")

        let newEntry = app.buttons["library.newEntry"].firstMatch
        XCTAssertTrue(newEntry.waitForExistence(timeout: 15), "the library screen offers no New Entry")
        press(newEntry)
        let photo = app.buttons["library.newEntry.photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10), "the New Entry menu offers no Photo")
        press(photo)

        let choosePhoto = app.buttons["imageCapture.choosePhoto"].firstMatch
        XCTAssertTrue(choosePhoto.waitForExistence(timeout: 15),
                      "New Entry > Photo did not open the image picker sheet")
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        press(cancel)

        waitUntil(25, "cancelling the picker did not land back on the list") {
            newEntry.exists && newEntry.isHittable
        }
        let rows = app.descendants(matching: .any).matching(identifier: "library.entryLink")
        waitUntil(20, "the untouched photo entry is still listed (\(rows.count) rows)") {
            rows.count == 0
        }
        XCTAssertFalse(app.descendants(matching: .any)
                        .matching(identifier: "entry.unavailable").firstMatch.exists,
                       "the owner was left on the gone-entry page")
    }

    /// An entry that survives leaving it: New Entry > Write, one typed character, Done. Ends
    /// on the entry's screen.
    private func openAKeptEntry(_ app: XCUIApplication) {
        openPlace(app, "sidebar.allEntries")
        let newEntry = app.buttons["library.newEntry"].firstMatch
        XCTAssertTrue(newEntry.waitForExistence(timeout: 15), "the library screen offers no New Entry")
        press(newEntry)
        let write = app.buttons["library.newEntry.write"].firstMatch
        XCTAssertTrue(write.waitForExistence(timeout: 10), "the New Entry menu offers no Write")
        press(write)

        let textView = app.textViews["editor.text"].firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 15), "Write did not open the editor")
        app.typeText("x")
        waitUntil(10, "the typed character never reached the text") {
            textView.value as? String == "x"
        }
        let done = app.buttons["editor.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done button in the editor")
        press(done)
        XCTAssertTrue(app.buttons["detail.moreButton"].firstMatch.waitForExistence(timeout: 15),
                      "Done did not land on the new entry's screen")
    }

    // MARK: - Image add (picker precedent)

    /// Mirrors `JournalEditorUITests.testAddingACoverOpensTheRealPickerSheet` exactly:
    /// proves the real `ImageCapturePickerSheet` presents from the detail screen's
    /// "Capture Image…" button and is dismissible, without driving an actual pick.
    func testCapturingAnImageOpensTheRealPickerSheet() {
        let app = launchApp()
        openAKeptEntry(app)

        // Task 6 (#55): "Add Image…" moved from an in-body button to a row in the `⋯`
        // info sheet.
        let more = app.buttons["detail.moreButton"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15), "`⋯` toolbar button missing on detail")
        press(more)

        let captureButton = app.buttons["entryDetail.images.captureButton"].firstMatch
        XCTAssertTrue(captureButton.waitForExistence(timeout: 15),
                      "the info sheet must offer an Add Image… row")
        press(captureButton)

        let choosePhoto = app.buttons["imageCapture.choosePhoto"].firstMatch
        XCTAssertTrue(choosePhoto.waitForExistence(timeout: 15),
                      "tapping Add Image… did not present the real image picker sheet")

        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        press(cancel)

        // Back on the detail screen with the info sheet closed — reopening it and
        // seeing the same row again proves Cancel dismissed the picker only, not the
        // whole screen.
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        press(more)
        XCTAssertTrue(app.buttons["entryDetail.images.captureButton"].firstMatch.waitForExistence(timeout: 15),
                      "Cancel should dismiss the picker back to the still-open detail screen")
    }

    // MARK: - Library row thumbnail + remove round-trip

    /// `UITestImageSeed` fixture: a finalized blank entry with one real image already
    /// attached. Confirms the library row's merged accessibility label carries "Entry
    /// photo" (the thumbnail's own `accessibilityLabel` — `library.row.thumbnail` is
    /// NOT independently queryable, matching this row's own doc comment about
    /// `NavigationLink` flattening; `CaptureUITests.testRecordStopProducesFinishedEntry`
    /// is this project's precedent for reading a row's content off its merged label
    /// instead),
    /// then removes the image from the full-screen viewer and confirms the label no
    /// longer carries it — the round-trip the brief asks for, without a real
    /// `PhotosPicker` add.
    func testImageThumbnailAppearsOnLibraryRowAndDisappearsAfterRemoval() {
        let app = launchApp(seedImageEntry: true)
        openCapture(app)                    // #108: launch now lands on Home
        XCTAssertTrue(app.buttons["capture.record"].firstMatch.waitForExistence(timeout: 30),
                      "capture screen never appeared after openCapture")

        openPlace(app, "sidebar.allEntries")

        let entryLink = app.descendants(matching: .any)
            .matching(identifier: "library.entryLink").firstMatch
        XCTAssertTrue(entryLink.waitForExistence(timeout: 20))
        waitUntil(20, "the seeded entry's image never produced a library row thumbnail "
                  + "(row label: \(entryLink.label))") {
            entryLink.label.contains("Entry photo")
        }
        press(entryLink)

        let stripThumbnail = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'entryDetail.images.thumbnail.'"))
            .firstMatch
        XCTAssertTrue(stripThumbnail.waitForExistence(timeout: 15),
                      "the entry detail screen never showed the seeded image in its strip")
        press(stripThumbnail)

        let remove = app.buttons["entryDetail.images.remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 15),
                      "the full-screen viewer must offer a Remove action")
        press(remove)

        // The confirmation dialog's own action button has no accessibility identifier
        // and the SAME "Remove" label as the toolbar button that opened it — both are
        // on screen at once, so `app.buttons["Remove"]` can match either. Excluding the
        // toolbar button's identifier leaves only the dialog's action.
        let confirmRemove = app.buttons.matching(NSPredicate(
            format: "label == 'Remove' AND identifier != 'entryDetail.images.remove'")).firstMatch
        XCTAssertTrue(confirmRemove.waitForExistence(timeout: 15),
                      "removing an image must confirm before deleting")
        press(confirmRemove)

        // Task 6 (#55): the empty-images placeholder is gone — an empty strip renders
        // nothing (`imagesSection` -> `EmptyView()`). The strip's own identifier
        // disappearing is what proves the removal actually took.
        waitUntil(15, "the entry detail screen still shows an images strip after removal") {
            !app.descendants(matching: .any)
                .matching(identifier: "entryDetail.images.strip").firstMatch.exists
        }

        // Pop the detail screen back to the library first: `openPlace`'s reveal step
        // only pops ONE level (detail root → sidebar), and the entry detail screen sits
        // a level BELOW the library, not at the detail root itself.
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 15), "no way back from the entry detail screen")
        press(back)

        openPlace(app, "sidebar.allEntries")
        let entryLinkAfterRemoval = app.descendants(matching: .any)
            .matching(identifier: "library.entryLink").firstMatch
        waitUntil(20, "the library row's thumbnail did not disappear after the image was removed") {
            entryLinkAfterRemoval.exists && !entryLinkAfterRemoval.label.contains("Entry photo")
        }
    }

    /// An entry opened from the list is never discarded, even when it is empty. The seeded
    /// entry has no audio and no words; once its photo is removed nothing is in it. Write,
    /// then Done with nothing typed, must leave it on screen and in the list: only an entry
    /// New Entry just made may be thrown away.
    func testAnEmptyEntryOpenedFromTheListSurvivesWriteAndDone() {
        let app = launchApp(seedImageEntry: true)
        openPlace(app, "sidebar.allEntries")

        let entryLink = app.descendants(matching: .any)
            .matching(identifier: "library.entryLink").firstMatch
        XCTAssertTrue(entryLink.waitForExistence(timeout: 20), "the seeded entry is not listed")
        press(entryLink)

        let stripThumbnail = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'entryDetail.images.thumbnail.'"))
            .firstMatch
        XCTAssertTrue(stripThumbnail.waitForExistence(timeout: 15),
                      "the entry detail screen never showed the seeded image in its strip")
        press(stripThumbnail)
        let remove = app.buttons["entryDetail.images.remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 15),
                      "the full-screen viewer must offer a Remove action")
        press(remove)
        let confirmRemove = app.buttons.matching(NSPredicate(
            format: "label == 'Remove' AND identifier != 'entryDetail.images.remove'")).firstMatch
        XCTAssertTrue(confirmRemove.waitForExistence(timeout: 15),
                      "removing an image must confirm before deleting")
        press(confirmRemove)
        waitUntil(15, "the entry detail screen still shows an images strip after removal") {
            !app.descendants(matching: .any)
                .matching(identifier: "entryDetail.images.strip").firstMatch.exists
        }

        let write = app.buttons["detail.writeInvite.button"].firstMatch
        XCTAssertTrue(write.waitForExistence(timeout: 15), "the empty entry offers no Write")
        press(write)
        XCTAssertTrue(app.textViews["editor.text"].firstMatch.waitForExistence(timeout: 15),
                      "Write did not open the editor")
        let done = app.buttons["editor.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done button in the editor")
        press(done)

        let more = app.buttons["detail.moreButton"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15), "Done did not land on the entry's screen")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertTrue(more.exists, "the entry's screen closed after Done: the entry was discarded")

        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 15), "no way back from the entry detail screen")
        press(back)
        openPlace(app, "sidebar.allEntries")
        let rows = app.descendants(matching: .any).matching(identifier: "library.entryLink")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20),
                      "the empty entry opened from the list is no longer listed")
        XCTAssertEqual(rows.count, 1, "All Entries should still list the one seeded entry")
    }

    // MARK: - #121 crop + rotate

    /// Viewer → Crop → Rotate → Use → "Replace the original?" → Replace: the strip still has
    /// exactly one image, under a DIFFERENT id (the replacement at the old slot), and the
    /// viewer dismissed as it does after Remove.
    func testCroppingAnImageReplacesItUnderANewID() {
        let app = launchApp(seedImageEntry: true)
        openCapture(app)
        XCTAssertTrue(app.buttons["capture.record"].firstMatch.waitForExistence(timeout: 30))
        openPlace(app, "sidebar.allEntries")
        let entryLink = app.descendants(matching: .any).matching(identifier: "library.entryLink").firstMatch
        XCTAssertTrue(entryLink.waitForExistence(timeout: 20))
        waitUntil(20, "seeded image never produced a row thumbnail") { entryLink.label.contains("Entry photo") }
        press(entryLink)

        let thumbnails = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'entryDetail.images.thumbnail.'"))
        XCTAssertTrue(thumbnails.firstMatch.waitForExistence(timeout: 15))
        let idBefore = thumbnails.firstMatch.identifier
        press(thumbnails.firstMatch)

        let crop = app.buttons["entryDetail.images.crop"].firstMatch
        XCTAssertTrue(crop.waitForExistence(timeout: 15), "the viewer must offer Crop")
        press(crop)

        let rotate = app.buttons["imageFraming.rotate"].firstMatch
        XCTAssertTrue(rotate.waitForExistence(timeout: 15), "the framing screen never appeared")
        press(rotate)
        press(app.buttons["imageFraming.use"].firstMatch)

        // Dialog action vs. nothing else labelled Replace: the toolbar has no Replace button,
        // so the label alone is unambiguous here (unlike Remove's case above).
        let confirm = app.buttons["Replace"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 15), "a real framing must confirm before replacing")
        press(confirm)

        waitUntil(20, "the strip never showed the replacement") {
            thumbnails.count == 1 && thumbnails.firstMatch.identifier != idBefore
        }
        waitUntil(10, "the viewer did not dismiss after Replace") {
            !app.buttons["entryDetail.images.crop"].firstMatch.exists
        }
    }

    /// Use with NO change (no rotate, no drag) must do nothing: no dialog, same id.
    func testUsingAnUnchangedFramingDoesNotAskToReplace() {
        let app = launchApp(seedImageEntry: true)
        openCapture(app)
        XCTAssertTrue(app.buttons["capture.record"].firstMatch.waitForExistence(timeout: 30))
        openPlace(app, "sidebar.allEntries")
        let entryLink = app.descendants(matching: .any).matching(identifier: "library.entryLink").firstMatch
        XCTAssertTrue(entryLink.waitForExistence(timeout: 20))
        waitUntil(20, "seeded image never produced a row thumbnail") { entryLink.label.contains("Entry photo") }
        press(entryLink)
        let thumbnails = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'entryDetail.images.thumbnail.'"))
        XCTAssertTrue(thumbnails.firstMatch.waitForExistence(timeout: 15))
        let idBefore = thumbnails.firstMatch.identifier
        press(thumbnails.firstMatch)
        let crop = app.buttons["entryDetail.images.crop"].firstMatch
        XCTAssertTrue(crop.waitForExistence(timeout: 15), "the viewer must offer Crop")
        press(crop)
        XCTAssertTrue(app.buttons["imageFraming.use"].firstMatch.waitForExistence(timeout: 15))
        press(app.buttons["imageFraming.use"].firstMatch)

        XCTAssertFalse(app.buttons["Replace"].firstMatch.waitForExistence(timeout: 3),
                       "an identity framing must not offer to replace anything")
        XCTAssertTrue(app.buttons["entryDetail.images.crop"].firstMatch.waitForExistence(timeout: 10),
                      "the viewer stays up")
        // Library/Capture also have bare "Done" buttons; the viewer's carries an identifier.
        press(app.buttons["entryDetail.images.viewer.done"].firstMatch)
        XCTAssertTrue(thumbnails.firstMatch.waitForExistence(timeout: 10), "the strip never came back after Done")
        XCTAssertEqual(thumbnails.firstMatch.identifier, idBefore)
    }

    /// #201 (owner smoke of build 27): with the crop box at its starting size the handles sat
    /// on the edge of the screen. The seeded image is square, so in a portrait window it is
    /// as wide as the layout allows — the crop rectangle must stop 3/8 inch (about 57 pt on
    /// an iPhone) short of both sides, and of the bottom.
    func testCropRectangleStartsInsideTheScreenMargins() {
        let app = launchApp(seedImageEntry: true)
        openCapture(app)
        XCTAssertTrue(app.buttons["capture.record"].firstMatch.waitForExistence(timeout: 30))
        openPlace(app, "sidebar.allEntries")
        let entryLink = app.descendants(matching: .any).matching(identifier: "library.entryLink").firstMatch
        XCTAssertTrue(entryLink.waitForExistence(timeout: 20))
        waitUntil(20, "seeded image never produced a row thumbnail") { entryLink.label.contains("Entry photo") }
        press(entryLink)
        let thumbnails = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'entryDetail.images.thumbnail.'"))
        XCTAssertTrue(thumbnails.firstMatch.waitForExistence(timeout: 15))
        press(thumbnails.firstMatch)
        let crop = app.buttons["entryDetail.images.crop"].firstMatch
        XCTAssertTrue(crop.waitForExistence(timeout: 15), "the viewer must offer Crop")
        press(crop)

        let cropRect = app.descendants(matching: .any).matching(identifier: "imageFraming.cropRect").firstMatch
        XCTAssertTrue(cropRect.waitForExistence(timeout: 15), "the framing screen never appeared")
        // The preview decodes after the screen appears; until then the rectangle is empty.
        waitUntil(15, "the crop rectangle never took a size") { cropRect.frame.width > 50 }

        let screen = app.windows.firstMatch.frame
        let frame = cropRect.frame
        let margin: CGFloat = 57
        XCTAssertGreaterThanOrEqual(frame.minX - screen.minX, margin, "left handles too close to the edge")
        XCTAssertGreaterThanOrEqual(screen.maxX - frame.maxX, margin, "right handles too close to the edge")
        XCTAssertGreaterThanOrEqual(screen.maxY - frame.maxY, margin, "bottom handles too close to the edge")
    }

    /// #203: a two-finger pinch on the crop rectangle resizes it around its centre and keeps
    /// its shape, even though both fingers also start handle drags. XCUITest's pinch puts its
    /// two fingers on the rectangle's top-left and bottom-right corner handles. Without the
    /// pinch wiring those two drags shrink the rectangle off-centre, which the centre
    /// assertions catch. Not exercised here: a drag that moves the rectangle before the pinch
    /// is recognised (in the simulator the pinch reports first on every frame); that case is
    /// pinned by `CropInteractionTests`.
    func testPinchingShrinksTheCropRectangleAndKeepsItsShape() {
        let (cropRect, before) = openTheCropScreenAndPinchIn()
        let after = cropRect.frame
        XCTAssertGreaterThan(after.width, before.width * 0.2, "it must not collapse to the minimum")
        // The seeded image is square, so the rectangle starts square and a pinch must keep it so.
        XCTAssertEqual(after.width, after.height, accuracy: 3, "a pinch keeps the rectangle's shape")
        XCTAssertEqual(after.midX, before.midX, accuracy: 6, "a pinch scales around the centre, it does not slide")
        XCTAssertEqual(after.midY, before.midY, accuracy: 6)
    }

    /// #203: once a pinch has ended, a one-finger drag inside the rectangle moves it again.
    /// The view ends the pinch from its `pinching` gesture flag; if that never happens, every
    /// later drag is ignored and the handles and the move drag stay dead until the screen
    /// closes.
    func testADragStillMovesTheCropRectangleAfterAPinch() {
        let (cropRect, _) = openTheCropScreenAndPinchIn()
        let pinched = cropRect.frame

        let centre = cropRect.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        centre.press(forDuration: 0.1, thenDragTo: centre.withOffset(CGVector(dx: 40, dy: 0)))
        waitUntil(10, "a drag after the pinch never moved the crop rectangle "
                  + "(before \(pinched), now \(cropRect.frame))") {
            cropRect.frame.midX >= pinched.midX + 20
        }
        let moved = cropRect.frame
        XCTAssertEqual(moved.width, pinched.width, accuracy: 2, "a move drag never resizes")
        XCTAssertEqual(moved.midY, pinched.midY, accuracy: 6, "a sideways drag does not move it up or down")
    }

    /// Seeded entry -> viewer -> Crop, then a two-finger pinch in on the crop rectangle. Returns
    /// the rectangle and its frame from before the pinch, once the pinch has shrunk it. The
    /// fingers land on the top-left and bottom-right handles, so two handle drags are in play
    /// alongside the pinch.
    private func openTheCropScreenAndPinchIn(file: StaticString = #filePath,
                                             line: UInt = #line) -> (XCUIElement, CGRect) {
        let app = launchApp(seedImageEntry: true)
        openCapture(app)
        XCTAssertTrue(app.buttons["capture.record"].firstMatch.waitForExistence(timeout: 30), file: file, line: line)
        openPlace(app, "sidebar.allEntries")
        let entryLink = app.descendants(matching: .any).matching(identifier: "library.entryLink").firstMatch
        XCTAssertTrue(entryLink.waitForExistence(timeout: 20), file: file, line: line)
        waitUntil(20, "seeded image never produced a row thumbnail", file: file, line: line) {
            entryLink.label.contains("Entry photo")
        }
        press(entryLink)
        let thumbnails = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'entryDetail.images.thumbnail.'"))
        XCTAssertTrue(thumbnails.firstMatch.waitForExistence(timeout: 15), file: file, line: line)
        press(thumbnails.firstMatch)
        let crop = app.buttons["entryDetail.images.crop"].firstMatch
        XCTAssertTrue(crop.waitForExistence(timeout: 15), "the viewer must offer Crop", file: file, line: line)
        press(crop)

        let cropRect = app.descendants(matching: .any).matching(identifier: "imageFraming.cropRect").firstMatch
        XCTAssertTrue(cropRect.waitForExistence(timeout: 15), "the framing screen never appeared",
                      file: file, line: line)
        // The preview decodes after the screen appears; until then the rectangle is empty.
        waitUntil(15, "the crop rectangle never took a size", file: file, line: line) { cropRect.frame.width > 50 }

        let before = cropRect.frame
        cropRect.pinch(withScale: 0.5, velocity: -1)
        waitUntil(10, "the pinch never shrank the crop rectangle", file: file, line: line) {
            cropRect.frame.width < before.width * 0.8
        }
        return (cropRect, before)
    }
}
