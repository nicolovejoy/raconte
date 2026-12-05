import XCTest
@testable import Raconte

/// #170: every journal title is one size and one typeface (`TypeRole.journalTitle`, system
/// sans), the sidebar's top-level places are the biggest text in the sidebar
/// (`TypeRole.navigation`), and serif is reading text only. Source-level scans, comments
/// stripped — the rendered face is not reachable from XCUITest.
final class JournalTitleSourceTests: XCTestCase {

    private func source(_ path: String) throws -> String {
        strippingComments(try String(contentsOf: repoRoot().appendingPathComponent(path)))
    }

    /// Each `marker` line plus the modifier lines that follow it (lines starting with `.`,
    /// blank lines skipped), joined — the modifier chain of that one `Text`.
    private func chains(_ source: String, marker: String) -> [String] {
        let lines = source.components(separatedBy: "\n")
        var result: [String] = []
        for (i, line) in lines.enumerated() where line.contains(marker) {
            var chain = line
            var j = i + 1
            while j < lines.count {
                let t = lines[j].trimmingCharacters(in: .whitespaces)
                if t.isEmpty { j += 1; continue }
                guard t.hasPrefix(".") else { break }
                chain += "\n" + t
                j += 1
            }
            result.append(chain)
        }
        return result
    }

    private func assertJournalTitleChain(_ chain: String, _ label: String,
                                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(chain.contains("TypeRole.journalTitle"), "\(label): not on the journalTitle role\n\(chain)", file: file, line: line)
        XCTAssertFalse(chain.contains("serif"), "\(label): still serif\n\(chain)", file: file, line: line)
        XCTAssertTrue(chain.contains(".lineLimit(1)"), "\(label): not one line\n\(chain)", file: file, line: line)
        XCTAssertTrue(chain.contains(".truncationMode(.tail)"), "\(label): no tail truncation\n\(chain)", file: file, line: line)
    }

    func testSidebarTopLevelPlacesWearNavigationAndJournalsWearJournalTitle() throws {
        let side = try source("Raconte/App/SidebarView.swift")
        XCTAssertTrue(side.contains("TypeRole.navigation.font"), "top-level places must use the navigation role")
        XCTAssertTrue(side.contains("TypeRole.journalTitle.font"), "journal rows must use the journalTitle role")
        for chain in chains(side, marker: "Text(row.title)") {
            XCTAssertTrue(chain.contains(".lineLimit(1)") && chain.contains(".truncationMode(.tail)"),
                          "sidebar titles truncate on one line\n\(chain)")
        }
    }

    func testHomeFaceOutAndSpineTitlesAreJournalTitles() throws {
        let home = try source("Raconte/Home/UI/HomeView.swift")
        let titles = chains(home, marker: "Text(journal.name)")
        XCTAssertEqual(titles.count, 2, "face-out caption and spine row")
        for chain in titles { assertJournalTitleChain(chain, "Home") }
        let faceOut = try XCTUnwrap(titles.first)
        XCTAssertTrue(faceOut.contains("faceOutCoverWidth"), "the face-out caption is capped at its cover's width\n\(faceOut)")
    }

    func testLibraryCoverBandTitlesAreJournalTitles() throws {
        let library = try source("Raconte/Library/UI/LibraryView.swift")
        let titles = chains(library, marker: "Text(name)")
        XCTAssertEqual(titles.count, 2, "cover-present and coverless header titles")
        for chain in titles { assertJournalTitleChain(chain, "Library header") }
    }

    func testJournalPickerRowTitleIsAJournalTitle() throws {
        let picker = try source("Raconte/Library/UI/JournalPickerSheet.swift")
        let titles = chains(picker, marker: "Text(journal.name)")
        XCTAssertEqual(titles.count, 1)
        for chain in titles { assertJournalTitleChain(chain, "Picker") }
    }

    func testNeutralCoverTileLetterIsSans() throws {
        let tile = try source("Raconte/Library/UI/NeutralCoverTile.swift")
        let letters = chains(tile, marker: "Text(letter)")
        XCTAssertEqual(letters.count, 1)
        XCTAssertFalse(letters[0].contains("serif"), letters[0])
    }

    /// Serif is reading text only: `TypeRole.reading`, the live transcript, and the Home
    /// empty-state title. Any other file that sets a serif design fails here.
    func testSerifLivesOnlyInReadingFiles() throws {
        let allowed: Set<String> = ["TypeScale.swift", "LiveTranscriptText.swift", "HomeView.swift"]
        let root = repoRoot().appendingPathComponent("Raconte")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            if url.path.contains("/Capture/Debug/") { continue }
            if strippingComments(try String(contentsOf: url)).contains("serif"),
               !allowed.contains(url.lastPathComponent) {
                offenders.append(url.lastPathComponent)
            }
        }
        XCTAssertEqual(offenders, [], "serif outside reading text")
        let home = try source("Raconte/Home/UI/HomeView.swift")
        XCTAssertEqual(home.components(separatedBy: "serif").count - 1, 1,
                       "HomeView keeps serif for the empty-state title only")
        XCTAssertTrue(chains(home, marker: "homeEmptyTitle").first?.contains("serif") ?? false)
    }
}
