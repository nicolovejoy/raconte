import XCTest
@testable import Raconte

final class TextStructureTests: XCTestCase {

    private func para(_ voice: String?, _ text: String) -> TranscriptAttribution.Paragraph {
        .init(voice: voice, text: text, hasApproximateBoundary: false)
    }

    func testBlankLineSplitsAndTagSetsVoice() {
        let p = TextStructure.paragraphs(fromText: "LN: Hi there.\n\nStill me.\n\nBN: Now me.")
        XCTAssertEqual(p.map(\.voice), ["ln", "ln", "bn"])
        XCTAssertEqual(p.map(\.text), ["Hi there.", "Still me.", "Now me."])
    }
    func testFirstUntaggedParagraphHasNoVoice() {
        XCTAssertEqual(TextStructure.paragraphs(fromText: "One.\n\nBN: Two.").map(\.voice), [nil, "bn"])
    }
    func testSingleNewlineStaysInsideTheParagraph() {
        XCTAssertEqual(TextStructure.paragraphs(fromText: "a\nb\n\nc").map(\.text), ["a\nb", "c"])
    }
    func testTagLookalikesAreText() {
        let p = TextStructure.paragraphs(fromText: "PS: call her\n\nln: x\n\nSaid LN: no\n\nLN:x")
        XCTAssertEqual(p.map(\.voice), [nil, nil, nil, nil])
        XCTAssertEqual(p.map(\.text), ["PS: call her", "ln: x", "Said LN: no", "LN:x"])
    }
    func testBareTagParagraphIsDroppedAndItsVoiceCarries() {
        let p = TextStructure.paragraphs(fromText: "LN:\n\nHello")
        XCTAssertEqual(p.map(\.voice), ["ln"])
        XCTAssertEqual(p.map(\.text), ["Hello"])
    }
    func testCRLFAndSpaceOnlyBlankLines() {
        XCTAssertEqual(TextStructure.paragraphs(fromText: "a\r\n \t\r\nb").map(\.text), ["a", "b"])
    }
    func testEmptyTextHasNoParagraphs() {
        XCTAssertTrue(TextStructure.paragraphs(fromText: " \n\n ").isEmpty)
    }
    func testEditorTextTagsOnlyOnChange() {
        let p = [para("ln", "A"), para("ln", "B"), para("bn", "C"), para(nil, "D"), para("zz", "E")]
        XCTAssertEqual(TextStructure.editorText(from: p), "LN: A\n\nB\n\nBN: C\n\nD\n\nE")
    }
    func testEditorTextTrimsAndDropsEmpty() {
        XCTAssertEqual(TextStructure.editorText(from: [para(nil, "\n A \n"), para(nil, "  "), para(nil, "B")]),
                       "A\n\nB")
    }
    func testRoundTrip() {
        let p = [para(nil, "A\nA2"), para("bn", "B"), para("bn", "C"), para("ln", "D")]
        XCTAssertEqual(TextStructure.paragraphs(fromText: TextStructure.editorText(from: p)), p)
    }
    func testStrippingTags() {
        XCTAssertEqual(TextStructure.strippingTags("LN: A\n\nB\n\nBN: C"), "A\n\nB\n\nC")
        XCTAssertEqual(TextStructure.strippingTags("PS: A"), "PS: A")
    }
    func testStrippingTagsLeavesSeparatorsByteForByte() {
        XCTAssertEqual(TextStructure.strippingTags("LN: a\r\n \t\r\n\r\n BN:\tb\nLN: c\n\nLN:\n\nd"),
                       "a\r\n \t\r\n\r\nb\nLN: c\n\n\n\nd")
    }
}
