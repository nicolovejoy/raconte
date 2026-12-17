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

    // MARK: - Helpers

    private func host(images: [ImageSidecar], width: CGFloat) async throws -> NSView {
        let library = LibraryScreenModel(
            capturesRoot: AppContainer.capturesRoot(containerRoot: containerRoot),
            journalsContainerRoot: containerRoot)
        let model = TranscriptEditorModel(captureID: captureID,
                                          store: FakeEditorStore.editable(currentText: words))
        let view = NSHostingView(rootView: TranscriptEditorView(
            model: model, library: library, captureID: captureID, images: images)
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
                                                      color: (UInt8(60 + index * 120), 90, 160))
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
            if Date() > deadline { return XCTFail(message) }
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func textView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        return view.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }

    /// The photo column is the one scroll view that does not hold the text.
    private func showsPhotos(_ view: NSView) -> Bool {
        scrollViews(in: view).contains { textView(in: $0) == nil && $0.frame.width > 100 }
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
