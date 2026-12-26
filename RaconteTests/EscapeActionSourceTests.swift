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
        XCTAssertTrue(entry.contains("onEscape(enabled: isOnTop)"),
                      "Esc under anything presented over the entry must not pop the entry as well")
        try assert(in: entry, propertyNamed: "isOnTop", names: [
            "showingEditor", "showingRevisionHistory", "showingInfoSheet", "metadata.isPresenting",
            "showingImagePicker", "showingDirectImagePick", "directPickCovering",
            "showingImageViewer", "showingTrashConfirmation", "trashFailed", "editSaveFailed",
            "imageAddFailed",
        ])
        XCTAssertTrue(entry.contains("onCoveringChange: { directPickCovering = $0 }"),
                      "the direct pick's framing step and alert outlast its isPresented flag")
    }

    func testEntryMetadataPresenterReportsEverySheetAndAlert() throws {
        let presenter = try source("Raconte/Library/UI/EntryMetadataSheets.swift")
        try assert(in: presenter, propertyNamed: "isPresenting", names: [
            "showingJournalPicker", "pendingNewJournalPrompt", "showingNewJournalPrompt",
            "showingBackdatePicker", "moveFailed", "backdateFailed", "createFailed",
        ])
    }

    /// The cover lightbox binds `.cancelAction` itself, so the editor's must be absent
    /// while it, or anything else the editor presents, is up.
    func testJournalEditorGivesUpEscWhileAScreenIsOverIt() throws {
        let editor = try source("Raconte/Library/UI/JournalEditorView.swift")
        XCTAssertTrue(editor.contains("onEscape(enabled: journal == nil || isOnTop)"),
                      "Esc under anything presented over the editor must not pop it, and "
                      + "the Journal Unavailable screen must still have Esc")
        try assert(in: editor, propertyNamed: "isOnTop", names: [
            "renameFailed", "voiceLabelsFailed", "spanFailed", "showingCoverPicker",
            "showingDirectCoverPick", "directPickCovering", "showingCoverLightbox",
            "showingDeleteConfirmation", "deleteFailed",
        ])
        XCTAssertTrue(editor.contains("onCoveringChange: { directPickCovering = $0 }"))
    }

    func testDirectImagePickReportsItsFramingStepAndAlert() throws {
        let pick = try source("Raconte/Library/UI/DirectImagePick.swift")
        XCTAssertTrue(pick.contains(".onChange(of: framingQueue.head != nil || pickError)"))
    }

    func testTheUnavailableEntryScreenWiresEsc() throws {
        let content = try source("Raconte/App/ContentView.swift")
        let start = try XCTUnwrap(content.range(of: "\"entry.unavailable\""))
        let end = try XCTUnwrap(content.range(of: "case .journalEditor", range: start.upperBound..<content.endIndex))
        XCTAssertTrue(content[start.upperBound..<end.lowerBound].contains(".onEscape { services.router.escape() }"))
    }

    /// Deleting one place's Esc must fail here, so the call sites are counted.
    func testEveryTopLevelPlaceWiresEsc() throws {
        let content = try source("Raconte/App/ContentView.swift")
        XCTAssertEqual(occurrences(of: ".escapesFromRoot(services.router)", in: content), 5,
                       "Capture, Search, About, Debug and Debug's Release stand-in")
        XCTAssertEqual(occurrences(of: "onEscape: listEscape", in: content), 3,
                       "All Entries, a journal and Trash")
    }

    private func occurrences(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    /// Asserts that the body of `private var <name>: Bool { ... }` (or `var`) mentions
    /// every one of `names` as a whole word.
    private func assert(in text: String, propertyNamed name: String, names: [String],
                        file: StaticString = #filePath, line: UInt = #line) throws {
        let head = try XCTUnwrap(text.range(of: "var \(name): Bool {"),
                                 "no property \(name)", file: file, line: line)
        var depth = 1
        var index = head.upperBound
        while index < text.endIndex, depth > 0 {
            if text[index] == "{" { depth += 1 }
            if text[index] == "}" { depth -= 1 }
            index = text.index(after: index)
        }
        let words = Set(text[head.upperBound..<index]
            .split { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "_") }
            .map(String.init))
        for flag in names {
            XCTAssertTrue(words.contains(flag), "\(name) does not name \(flag)", file: file, line: line)
        }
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
