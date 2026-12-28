import XCTest

/// `EntryAction` holds the words and icon for Edit, Move to Journal, Move to Trash and New
/// Journal. This pins that no other app file spells them out.
final class EntryActionSourceTests: XCTestCase {
    private let shared = "EntryAction.swift"

    func testNoOtherFileSpellsAnActionOut() throws {
        let app = repoRoot().appendingPathComponent("Raconte")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        XCTAssertTrue(files.contains { $0.lastPathComponent == shared }, "the scan found no sources")
        for url in files where url.lastPathComponent != shared {
            for literal in spelledOutActions(in: try String(contentsOf: url, encoding: .utf8)) {
                XCTFail("\(url.lastPathComponent) spells out \(literal); use EntryAction")
            }
        }
    }

    func testTheScanSeesALiteral() {
        XCTAssertEqual(spelledOutActions(in: #"Button("Move to Trash") {}"#), [#""Move to Trash""#])
        XCTAssertEqual(spelledOutActions(in: #"// "Move to Trash""#), [])
        XCTAssertEqual(
            spelledOutActions(in: #".confirmationDialog("Move \(count) entries to journal", isPresented: $shown) {}"#),
            [#"confirmationDialog("Move \(…) to journal"#])
        XCTAssertEqual(spelledOutActions(in: #"Button("Move to Journal\u{2026}") {}"#), [#""Move to Journal…""#])
        XCTAssertEqual(
            spelledOutActions(in: """
                .confirmationDialog(
                    "Move \\(count) entries to journal",
                    isPresented: $shown) {}
                """),
            [#"confirmationDialog("Move \(…) to journal"#])
    }

    private let literals = [
        #""Move to Trash""#,
        #""Move to Journal…""#,
        #""Move to journal""#,
        #""Move…""#,
        #""New Journal…""#,
        #""New Journal""#,
        #""Edit Transcript""#,
        #""Edit transcript""#,
        #""Edit entry""#,
        #"systemImage: "folder""#,
    ]

    /// The action words `source` spells out in code; comments don't count.
    private func spelledOutActions(in source: String) -> [String] {
        // A title may write its ellipsis as an escape; match both spellings.
        let code = strippingComments(source).replacingOccurrences(of: #"\u{2026}"#, with: "…")
        var hits = literals.filter { code.contains($0) }
        // The move confirmation carries a count, so it is matched by its two ends.
        if code.range(of: #"confirmationDialog\(\s*"Move \\\(.*to journal"#, options: .regularExpression) != nil {
            hits.append(#"confirmationDialog("Move \(…) to journal"#)
        }
        return hits
    }
}
