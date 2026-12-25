#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Raconte

/// The real editor hosted off screen on the Mac, resized across the 850-point limit. UI
/// tests run on an iPhone simulator, which never shows the photos.
@MainActor
final class EditorPhotoColumnLayoutTests: XCTestCase {

    private let captureID = ULID.make()
    private var containerRoot: URL!
    private var window: NSWindow!
    private let words = "the machine heard these words"

    override func setUp() async throws {
        containerRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("EditorPhotos-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        window?.contentView = nil
        window = nil
        try? FileManager.default.removeItem(at: containerRoot)
    }

    func testCrossingTheLimitKeepsTheTextViewItsWordsAndItsCursor() async throws {
        let images = try writeImages(2)
        let view = try await host(images: images, width: 700)
        let narrow = try XCTUnwrap(textView(in: view))
        XCTAssertFalse(showsPhotos(view), "photos at 700 points")

        narrow.insertText("typed ", replacementRange: NSRange(location: 4, length: 0))
        narrow.setSelectedRange(NSRange(location: 7, length: 3))
        let edited = narrow.string
        XCTAssertNotEqual(edited, words)

        window.setContentSize(NSSize(width: 1200, height: 700))
        try await waitUntil("photos never appeared at 1200 points") { self.showsPhotos(view) }
        attachPicture(of: view, named: "editor-photos-wide")
        let wide = try XCTUnwrap(textView(in: view))
        XCTAssertTrue(wide === narrow, "the text view was rebuilt on the way out")
        XCTAssertEqual(wide.string, edited)
        XCTAssertEqual(wide.selectedRange(), NSRange(location: 7, length: 3))
        let textLeft = wide.convert(wide.bounds, to: view).minX
        XCTAssertEqual(textLeft, 600, accuracy: 40, "the text should start at the halfway line")

        window.setContentSize(NSSize(width: 700, height: 700))
        try await waitUntil("photos never left at 700 points") { !self.showsPhotos(view) }
        let back = try XCTUnwrap(textView(in: view))
        XCTAssertTrue(back === narrow, "the text view was rebuilt on the way back")
        XCTAssertEqual(back.string, edited)
        XCTAssertEqual(back.selectedRange(), NSRange(location: 7, length: 3))
    }

    func testAnEntryWithNoPhotosKeepsOneColumnWhenWide() async throws {
        let view = try await host(images: [], width: 1200)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(showsPhotos(view))
    }

    /// Reads the colour actually drawn in the column: a page that stays blank, spins or says
    /// it can't be read fails here. Scrolls to the second page and back, since a page gives up
    /// its bitmap when it leaves.
    func testPagesAreDrawnInOrderAndComeBackAfterScrollingAway() async throws {
        let images = try writeImages(2)
        let view = try await host(images: images, width: 1200)
        try await waitUntil("the first page was never drawn") { self.drawsPage(0, in: view) }

        let column = try XCTUnwrap(photoScrollView(in: view))
        let document = try XCTUnwrap(column.documentView)
        let end = document.frame.height - column.contentView.bounds.height
        XCTAssertGreaterThan(end, 400, "two pages should be taller than the window")
        scroll(column, to: end)
        try await waitUntil("the second page was never drawn") { self.drawsPage(1, in: view) }

        scroll(column, to: 0)
        try await waitUntil("the first page did not come back") { self.drawsPage(0, in: view) }
    }

    // The two tests below never compare the scroll view's own offset with a wanted one: where
    // its zero is differs between macOS versions (about 25 points on CI's). They compare the
    // place the column wrote, and how far the scroll view moved. Three pages, so the second
    // can reach the top edge; 900 points, since CI's screen is narrower than 1200.

    func testThePhotosOpenWhereTheEntryScreenLeftThem() async throws {
        let images = try writeImages(3)
        let second = PhotoColumnPlace(imageID: images[1].id, share: 0)
        place.value = second
        let view = try await host(images: images, width: 900)
        // At rest the middle of the column is the first page.
        try await waitUntil("the second page was never drawn") { self.drawsPage(1, in: view) }
        // Opening must not write the column's own start over the place.
        try await waitUntil("the place was written over") { self.wrote(second, images, in: view) }

        let column = try XCTUnwrap(photoScrollView(in: view))
        let atSecond = column.contentView.bounds.origin.y
        place.value = PhotoColumnPlace(imageID: images[0].id, share: 0)
        let onePage = pageHeights(images, in: column)[0] + PhotoColumnGeometry.spacing
        try await waitUntil("the column was not one page below the first") {
            abs(atSecond - column.contentView.bounds.origin.y - onePage) < 2
        }
    }

    func testScrollingWritesThePlaceAndAChangedPlaceMovesTheColumn() async throws {
        let images = try writeImages(3)
        let view = try await host(images: images, width: 900)
        try await waitUntil("the first page was never drawn") { self.drawsPage(0, in: view) }
        let column = try XCTUnwrap(photoScrollView(in: view))
        let rest = column.contentView.bounds.origin.y

        let wanted = PhotoColumnPlace(imageID: images[1].id, share: 0.05)
        scroll(column, to: rest + (try XCTUnwrap(offset(of: wanted, images, in: column))))
        try await waitUntil("scrolling never wrote the place") { self.wrote(wanted, images, in: view) }

        // What the other screen's column does when it is scrolled.
        let moved = PhotoColumnPlace(imageID: images[0].id, share: 0.5)
        place.value = moved
        let target = try XCTUnwrap(offset(of: moved, images, in: column))
        try await waitUntil("a changed place never moved the column") {
            abs(column.contentView.bounds.origin.y - rest - target) < 2
        }
    }

    // MARK: - Helpers

    @Observable final class PlaceBox { var value: PhotoColumnPlace? }
    private let place = PlaceBox()

    private struct Hosted: View {
        let model: TranscriptEditorModel
        let library: LibraryScreenModel
        let captureID: String
        let images: [ImageSidecar]
        @Bindable var place: PlaceBox

        var body: some View {
            TranscriptEditorView(model: model, library: library, captureID: captureID,
                                 item: .constant(EntryListItem(captureID: captureID, capturedAt: Date(),
                                                               metadata: EntryMetadata())),
                                 images: images, photoPlace: $place.value,
                                 discardsIfUntouched: false)
        }
    }

    /// Every test page is 600 by 800. The clip view's width, not the scroll view's: CI's Mac
    /// always shows its scroll bars, and they take 17 points from the column.
    private func pageHeights(_ images: [ImageSidecar], in column: NSScrollView) -> [CGFloat] {
        let width = column.contentView.bounds.width - 2 * PhotoColumnGeometry.padding
        return images.map { _ in width / 0.75 }
    }

    private func offset(of place: PhotoColumnPlace, _ images: [ImageSidecar],
                        in column: NSScrollView) -> CGFloat? {
        PhotoColumnGeometry.offset(of: place, ids: images.map(\.id),
                                   heights: pageHeights(images, in: column))
    }

    /// The column wrote this place, give or take a pixel's rounding. Compared as offsets: a
    /// point above a page's top is the page before it, with a share just over 1.
    private func wrote(_ wanted: PhotoColumnPlace, _ images: [ImageSidecar], in view: NSView) -> Bool {
        guard let column = photoScrollView(in: view), let written = place.value,
              let a = offset(of: written, images, in: column),
              let b = offset(of: wanted, images, in: column) else { return false }
        return abs(a - b) < 2
    }

    /// Two reds, alternating, so a third page does not overflow.
    private func pageRed(_ index: Int) -> UInt8 { UInt8(60 + (index % 2) * 120) }

    private func scroll(_ column: NSScrollView, to y: CGFloat) {
        column.contentView.scroll(to: NSPoint(x: 0, y: y))
        column.reflectScrolledClipView(column.contentView)
    }

    /// The middle of the photo column is the page's own flat colour.
    private func drawsPage(_ index: Int, in view: NSView) -> Bool {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh / 2)?
            .usingColorSpace(.sRGB) else { return false }
        // Wide, because the display's colour profile shifts the values (90 was drawn as 118).
        // The pages are 120 apart in red, so one can never pass for the other.
        func near(_ value: CGFloat, _ wanted: UInt8) -> Bool { abs(value * 255 - CGFloat(wanted)) < 50 }
        return near(color.redComponent, pageRed(index)) && near(color.greenComponent, 90)
            && near(color.blueComponent, 160)
    }

    private func host(images: [ImageSidecar], width: CGFloat) async throws -> NSView {
        let library = LibraryScreenModel(
            capturesRoot: AppContainer.capturesRoot(containerRoot: containerRoot),
            journalsContainerRoot: containerRoot)
        let model = TranscriptEditorModel(captureID: captureID,
                                          store: FakeEditorStore.editable(currentText: words))
        let view = NSHostingView(rootView: Hosted(
            model: model, library: library, captureID: captureID, images: images, place: place)
            .environment(\.colorScheme, .light))
        view.sizingOptions = []
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 700),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        await model.open()
        try await waitUntil("the editor never loaded") { self.textView(in: view)?.string == self.words }
        return view
    }

    /// Two portrait pages, stored the way the app stores them.
    private func writeImages(_ count: Int) throws -> [ImageSidecar] {
        let directory = SegmentLayout.captureDirectory(
            capturesRoot: AppContainer.capturesRoot(containerRoot: containerRoot), captureID: captureID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try (0..<count).map { index in
            let data = ImageThumbnailerTests.makeJPEG(width: 600, height: 800,
                                                      color: (pageRed(index), 90, 160))
            let sidecar = ImageSidecar(id: ULID.make(), originalExtension: "jpg", mime: "image/jpeg",
                                       bytes: data.count, sha256: ImageStore.sha256Hex(data),
                                       width: 600, height: 800, capturedAt: nil, addedAt: Date())
            try ImageStore.writeOriginal(data, captureDirectory: directory, imageID: sidecar.id, ext: "jpg")
            try ImageStore.writeSidecar(sidecar, captureDirectory: directory)
            return sidecar
        }
    }

    private func waitUntil(_ message: String, _ predicate: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !predicate() {
            if Date() > deadline { return XCTFail(message + " " + geometryNote()) }
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// What a failed wait saw. CI's Mac lays the column out differently from a developer's.
    private func geometryNote() -> String {
        guard let view = window.contentView, let column = photoScrollView(in: view) else { return "[no column]" }
        return "[frame \(column.frame) clip \(column.contentView.bounds) "
            + "document \(column.documentView?.frame ?? .zero) insets \(column.contentInsets) "
            + "scrollers \(column.scrollerStyle.rawValue) scale \(window.backingScaleFactor) "
            + "window \(window.frame.size) place \(String(describing: place.value))]"
    }

    private func textView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        return view.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }

    /// The photo column is the one scroll view that does not hold the text.
    private func showsPhotos(_ view: NSView) -> Bool {
        photoScrollView(in: view) != nil
    }

    private func photoScrollView(in view: NSView) -> NSScrollView? {
        scrollViews(in: view).first { textView(in: $0) == nil && $0.frame.width > 100 }
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews(in: $0) }
    }

    private func attachPicture(of view: NSView, named name: String) {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return }
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
