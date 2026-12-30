import XCTest

/// One New Journal alert, `newJournalPrompt`, serves every caller. This pins that no other
/// file builds its own. The scan is for the alert, not the placeholder string: the journal
/// editor has an ordinary "Journal name" field of its own.
final class NewJournalPromptSourceTests: XCTestCase {
    private let shared = "NewJournalPrompt.swift"

    func testOnlyTheSharedPromptBuildsTheAlert() throws {
        let app = repoRoot().appendingPathComponent("Raconte")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        var builders: [String] = []
        for url in files {
            let source = strippingComments(try String(contentsOf: url, encoding: .utf8))
            if alertBlocks(in: source).contains(where: { $0.contains("TextField(\"Journal name\"") }) {
                builders.append(url.lastPathComponent)
            }
        }
        XCTAssertEqual(builders.sorted(), [shared])
    }

    /// Each `alert(…)` call's arguments together with its first trailing closure, the actions.
    /// No leading dot: inside a `View` extension the call is written without one.
    private func alertBlocks(in source: String) -> [Substring] {
        var blocks: [Substring] = []
        var rest = source[...]
        while let call = rest.range(of: "alert(") {
            rest = rest[call.upperBound...]
            var end = closing(")", opening: "(", in: rest, depth: 1)
            let after = rest[end...].drop(while: \.isWhitespace)
            if after.first == "{" {
                end = closing("}", opening: "{", in: after.dropFirst(), depth: 1)
            }
            blocks.append(rest[..<end])
        }
        return blocks
    }

    /// The index just past the delimiter that brings `depth` to zero.
    private func closing(_ close: Character, opening: Character,
                         in text: Substring, depth: Int) -> Substring.Index {
        var depth = depth
        for index in text.indices {
            if text[index] == opening { depth += 1 }
            if text[index] == close { depth -= 1 }
            if depth == 0 { return text.index(after: index) }
        }
        return text.endIndex
    }
}
