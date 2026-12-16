#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Raconte

/// The real screen, hosted off screen on the Mac. A macOS `Form` with no stated style lays
/// out as columns: centred, never scrolling, with a long preview running off both ends of
/// the window. UI tests run on the iOS simulator, where the default is already grouped, so
/// only a Mac test can see it.
@MainActor
final class FindReplaceLayoutTests: XCTestCase {

    private let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("RaconteReplaceLayout-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testFormScrollsWhenIdle() throws {
        let model = makeModel(entries: 0)
        let scroll = try XCTUnwrap(host(model, named: "find-replace-idle"), "the form has no scroll view")
        XCTAssertGreaterThan(scroll.documentView?.frame.height ?? 0, 0)
    }

    func testLongPreviewIsTallerThanTheWindowAndScrolls() async throws {
        let model = makeModel(entries: 20)
        model.find = "Elen"
        model.replacement = "Ellen"
        await model.preview()
        XCTAssertEqual(model.previews.count, 20)

        let scroll = try XCTUnwrap(host(model, named: "find-replace-long"), "the form has no scroll view")
        XCTAssertGreaterThan(scroll.documentView?.frame.height ?? 0, scroll.frame.height)
    }

    private func makeModel(entries: Int) -> ReplaceScreenModel {
        let library = ReplaceLibraryFake()
        let ids = (0..<entries).map { _ in ULID.make() }
        library.replaceableEntries = ids.map {
            EntryListItem(captureID: $0, capturedAt: Date(timeIntervalSince1970: 1_700_000_000))
        }
        for id in ids {
            library.put(id, text: "It rained a lot this week, and then Elen came over with the dog and we walked to the lake.")
        }
        return ReplaceScreenModel(library: library,
                                  corrections: CorrectionsStore(fileURL: AppContainer.correctionsURL(containerRoot: dir)))
    }

    /// Lays the screen out in a window that is never shown, attaches a picture of it, and
    /// returns the form's scroll view.
    private func host(_ model: ReplaceScreenModel, named name: String) throws -> NSScrollView? {
        let view = NSHostingView(rootView: FindReplaceView(model: model, router: AppRouter())
            .environment(\.colorScheme, .light))
        view.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        return Self.scrollView(in: view)
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }
}
#endif
