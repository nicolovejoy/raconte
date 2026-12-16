#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Raconte

/// The real sheet, hosted off screen on the Mac. A macOS `Form` with no stated style lays
/// out as columns: centred, never scrolling, with a long preview running off both ends of
/// the window. UI tests run on the iOS simulator, where the default is already grouped, so
/// only a Mac test can see it.
@MainActor
final class FixNameLayoutTests: XCTestCase {

    func testFormScrollsWhenIdle() throws {
        let model = makeModel(entries: 0)
        let scroll = try XCTUnwrap(host(model, named: "fix-name-idle"), "the form has no scroll view")
        XCTAssertGreaterThan(scroll.documentView?.frame.height ?? 0, 0)
    }

    func testLongPreviewIsTallerThanTheWindowAndScrolls() async throws {
        let model = makeModel(entries: 20)
        model.right = "Ellen"
        await model.preview()
        XCTAssertEqual(model.previews.count, 20)

        let scroll = try XCTUnwrap(host(model, named: "fix-name-long"), "the form has no scroll view")
        XCTAssertGreaterThan(scroll.documentView?.frame.height ?? 0, scroll.frame.height)
    }

    private func makeModel(entries: Int) -> FixNameModel {
        let library = ReplaceLibraryFake()
        let ids = (0..<entries).map { _ in ULID.make() }
        library.replaceableEntries = ids.map {
            EntryListItem(captureID: $0, capturedAt: Date(timeIntervalSince1970: 1_700_000_000))
        }
        for id in ids {
            library.put(id, text: "It rained a lot this week, and then Elen came over with the dog and we walked to the lake.")
        }
        return FixNameModel(library: library, wrong: "Elen")
    }

    /// Lays the screen out in a window that is never shown, attaches a picture of it, and
    /// returns the form's scroll view.
    private func host(_ model: FixNameModel, named name: String) throws -> NSScrollView? {
        let view = NSHostingView(rootView: FixNameSheet(model: model)
            .environment(\.colorScheme, .light))
        view.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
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
