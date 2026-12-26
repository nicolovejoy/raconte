import XCTest

/// Esc pops one level. A key shortcut cannot be pressed from a unit test, and the Mac has
/// no UI suite, so these scan the source (comments stripped) for the wiring.
final class EscapeActionSourceTests: XCTestCase {
    /// Files allowed to bind `.cancelAction` themselves: each closes its own sheet or edit.
    /// Every other screen goes through `onEscape`, which lives in `EscapeAction.swift`.
    private let cancelActionOwners: Set<String> = [
        "EscapeAction.swift",
        "TranscriptEditorView.swift",
        "ImageFramingView.swift",
        "JournalCoverLightbox.swift",
        "EntryInfoSheet.swift",
    ]

    func testEveryScreenWithALevelToPopWiresEsc() throws {
        for path in [
            "Raconte/Library/UI/EntryDetailView.swift",
            "Raconte/Library/UI/RevisionHistoryView.swift",
            "Raconte/Library/UI/JournalEditorView.swift",
            "Raconte/Library/UI/LibraryView.swift",
            "Raconte/Library/UI/TrashView.swift",
            "Raconte/App/ContentView.swift",
        ] {
            XCTAssertTrue(try source(path).contains(".onEscape"), "\(path) does not wire Esc")
        }
    }

    func testEntryScreenGivesUpEscWhileAScreenIsOverIt() throws {
        let entry = try source("Raconte/Library/UI/EntryDetailView.swift")
        XCTAssertTrue(entry.contains(
            "onEscape(enabled: !showingEditor && !showingRevisionHistory && !showingInfoSheet)"),
                      "Esc in the editor, Revision history or the More sheet must not pop the entry as well")
    }

    func testNoMenuCommandBindsEsc() throws {
        let commands = try source("Raconte/App/RaconteCommands.swift")
        XCTAssertFalse(commands.contains("cancelAction"))
        XCTAssertFalse(commands.contains(".escape"))
    }

    func testOnlyTheKnownFilesBindCancelAction() throws {
        let root = repoRoot().appendingPathComponent("Raconte")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var binders: Set<String> = []
        for case let url as URL in files where url.pathExtension == "swift" {
            if strippingComments(try String(contentsOf: url, encoding: .utf8)).contains("cancelAction") {
                binders.insert(url.lastPathComponent)
            }
        }
        XCTAssertEqual(binders, cancelActionOwners)
    }

    private func source(_ path: String) throws -> String {
        strippingComments(try String(contentsOf: repoRoot().appendingPathComponent(path), encoding: .utf8))
    }
}
