#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Raconte

/// The real entry screen hosted off screen on the Mac. Wide, the photos have the left half,
/// as in the transcript editor; narrow, they are the thumbnail strip. UI tests run on an
/// iPhone simulator, which never shows the column.
@MainActor
final class EntryDetailPhotoColumnLayoutTests: XCTestCase {

    private let captureID = ULID.make()
    private var containerRoot: URL!
    private var window: NSWindow!

    override func setUp() async throws {
        containerRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("EntryPhotos-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        window?.contentView = nil
        window = nil
        try? FileManager.default.removeItem(at: containerRoot)
    }

    func testWideShowsThePhotosInTheLeftHalfAndNarrowDoesNot() async throws {
        try writeImages(2)
        let view = host(width: 1200)
        try await waitUntil("the photo column never appeared at 1200 points") {
            self.photoColumn(in: view) != nil
        }
        let column = try XCTUnwrap(photoColumn(in: view))
        let frame = column.convert(column.bounds, to: view)
        XCTAssertEqual(frame.minX, 0, accuracy: 40)
        XCTAssertEqual(frame.width, 600, accuracy: 40, "the photos should have half the width")
        try await waitUntil("the first page was never drawn") { self.drawsFirstPage(in: view) }

        window.setContentSize(NSSize(width: 700, height: 700))
        try await waitUntil("the photo column never left at 700 points") {
            self.tallScrollViews(in: view).count == 1
        }

        window.setContentSize(NSSize(width: 1200, height: 700))
        try await waitUntil("the photo column never came back at 1200 points") {
            self.photoColumn(in: view) != nil
        }
    }

    func testAnEntryWithNoPhotosKeepsOneColumnWhenWide() async throws {
        let view = host(width: 1200)
        try await waitUntil("the entry screen never drew its reading scroll") {
            self.tallScrollViews(in: view).count == 1
        }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(tallScrollViews(in: view).count, 1, "only the reading scroll")
    }

    // MARK: - Helpers

    private func host(width: CGFloat) -> NSView {
        let library = LibraryScreenModel(
            capturesRoot: AppContainer.capturesRoot(containerRoot: containerRoot),
            journalsContainerRoot: containerRoot)
        let item = EntryListItem(captureID: captureID, capturedAt: Date())
        let view = NSHostingView(rootView: NavigationStack {
            EntryDetailView(model: library, item: item, pagingEnabled: false, onPage: { _ in })
        }.environment(\.colorScheme, .light))
        view.sizingOptions = []
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 700),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return view
    }

    /// Portrait pages, stored the way the app stores them. Blue, which nothing else on the
    /// entry screen is.
    private func writeImages(_ count: Int) throws {
        let directory = SegmentLayout.captureDirectory(
            capturesRoot: AppContainer.capturesRoot(containerRoot: containerRoot), captureID: captureID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for _ in 0..<count {
            let data = ImageThumbnailerTests.makeJPEG(width: 600, height: 800, color: (60, 90, 160))
            let sidecar = ImageSidecar(id: ULID.make(), originalExtension: "jpg", mime: "image/jpeg",
                                       bytes: data.count, sha256: ImageStore.sha256Hex(data),
                                       width: 600, height: 800, capturedAt: nil, addedAt: Date())
            try ImageStore.writeOriginal(data, captureDirectory: directory, imageID: sidecar.id, ext: "jpg")
            try ImageStore.writeSidecar(sidecar, captureDirectory: directory)
        }
    }

    /// The middle of the left half is the page's own flat colour.
    private func drawsFirstPage(in view: NSView) -> Bool {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh / 2)?
            .usingColorSpace(.sRGB) else { return false }
        func near(_ value: CGFloat, _ wanted: CGFloat) -> Bool { abs(value * 255 - wanted) < 50 }
        return near(color.redComponent, 60) && near(color.greenComponent, 90)
            && near(color.blueComponent, 160)
    }

    /// The column is a vertical scroll about half the window wide. The reading scroll is the
    /// other one; the thumbnail strip is 80 points tall and never this tall.
    private func photoColumn(in view: NSView) -> NSScrollView? {
        let tall = tallScrollViews(in: view)
        guard tall.count == 2 else { return nil }
        return tall.min { $0.convert($0.bounds, to: view).minX < $1.convert($1.bounds, to: view).minX }
    }

    private func tallScrollViews(in view: NSView) -> [NSScrollView] {
        scrollViews(in: view).filter { $0.frame.height > 300 && $0.frame.width > 100 }
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews(in: $0) }
    }

    private func waitUntil(_ message: String, _ predicate: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !predicate() {
            if Date() > deadline { return XCTFail(message) }
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
#endif
