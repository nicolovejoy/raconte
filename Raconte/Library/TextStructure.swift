import Foundation

/// Paragraphs and voices as plain editor text, and back.
///
/// Format: paragraphs are separated by blank lines (a line holding only spaces and
/// tabs); a single newline stays inside its paragraph. A paragraph may start with
/// `LN:` or `BN:` followed by whitespace or its end, which sets the voice; an untagged
/// paragraph keeps the voice before it. The tag and the whitespace after it are not
/// part of the text. Any other tag-like start (`PS:`, `ln:`, `LN:x`) is ordinary text.
/// Pure: no I/O, no clock.
enum TextStructure {

    private static let tags: [(prefix: String, voice: String)] = [
        ("LN:", StructureMarker.Voice.littleNico),
        ("BN:", StructureMarker.Voice.bigNico),
    ]

    /// One paragraph found in raw text. The ranges index the original string, so
    /// `strippingTags` can cut without disturbing the separators.
    private struct Block {
        /// The tag's voice, when the paragraph starts with one.
        var taggedVoice: String?
        /// From the paragraph's first character up to the start of its text: just the
        /// leading blanks and the tag with the whitespace after it when tagged, empty
        /// when not.
        var tagRange: Range<String.Index>
        /// The paragraph's text before trimming, after any tag.
        var text: Substring
    }

    /// The single place that decides what a paragraph and a tag are. `paragraphs(fromText:)`,
    /// `strippingTags(_:)` and `tagRanges(in:)` all read it.
    private static func scan(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var start: String.Index?
        var end = text.startIndex
        var index = text.startIndex

        func close() {
            guard let first = start else { return }
            blocks.append(block(text, first..<end))
            start = nil
        }

        while index < text.endIndex {
            // A line is everything up to a newline character ("\r\n" is one).
            let lineStart = index
            var lineEnd = lineStart
            while lineEnd < text.endIndex, !text[lineEnd].isNewline { lineEnd = text.index(after: lineEnd) }
            index = lineEnd < text.endIndex ? text.index(after: lineEnd) : lineEnd

            if text[lineStart..<lineEnd].allSatisfy({ $0 == " " || $0 == "\t" }) {
                close()
            } else {
                if start == nil { start = lineStart }
                end = lineEnd
            }
        }
        close()
        return blocks
    }

    private static func block(_ text: String, _ body: Range<String.Index>) -> Block {
        var cursor = body.lowerBound
        while cursor < body.upperBound, text[cursor] == " " || text[cursor] == "\t" {
            cursor = text.index(after: cursor)
        }
        for (prefix, voice) in tags where text[cursor..<body.upperBound].hasPrefix(prefix) {
            var after = text.index(cursor, offsetBy: prefix.count)
            guard after == body.upperBound || text[after].isWhitespace else { continue }
            while after < body.upperBound, text[after].isWhitespace { after = text.index(after: after) }
            return Block(taggedVoice: voice,
                         tagRange: body.lowerBound..<after,
                         text: text[after..<body.upperBound])
        }
        return Block(taggedVoice: nil,
                     tagRange: body.lowerBound..<body.lowerBound,
                     text: text[body])
    }

    /// The paragraphs in `text`. A tag-only paragraph is dropped and its voice carries
    /// to the next. The first paragraph with no tag has no voice.
    static func paragraphs(fromText text: String) -> [TranscriptAttribution.Paragraph] {
        var voice: String?
        var result: [TranscriptAttribution.Paragraph] = []
        for block in scan(text) {
            if let tagged = block.taggedVoice { voice = tagged }
            let body = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            result.append(.init(voice: voice, text: body, hasApproximateBoundary: false))
        }
        return result
    }

    /// Editor text for `paragraphs`: trimmed, empty ones dropped, joined by a blank
    /// line, with a tag wherever an `ln` or `bn` voice differs from the paragraph
    /// kept before it.
    static func editorText(from paragraphs: [TranscriptAttribution.Paragraph]) -> String {
        var previous: String?
        var parts: [String] = []
        for paragraph in paragraphs {
            let body = paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            var part = body
            if paragraph.voice != previous,
               let tag = tags.first(where: { $0.voice == paragraph.voice }) {
                part = tag.prefix + " " + body
            }
            previous = paragraph.voice
            parts.append(part)
        }
        return parts.joined(separator: "\n\n")
    }

    /// Where the paragraph-start tags stand in `text`: each range runs from the paragraph's
    /// first character through the tag and the whitespace after it. Fix a Name skips hits
    /// inside these on a flagged revision, so a find of `LN` never rewrites a voice.
    static func tagRanges(in text: String) -> [Range<String.Index>] {
        scan(text).filter { $0.taggedVoice != nil }.map(\.tagRange)
    }

    /// `text` without its paragraph-start tags (and the whitespace after each).
    /// Everything else, separators included, is left byte for byte.
    static func strippingTags(_ text: String) -> String {
        var result = ""
        var cursor = text.startIndex
        for block in scan(text) where block.taggedVoice != nil {
            result += text[cursor..<block.tagRange.lowerBound]
            cursor = block.tagRange.upperBound
        }
        result += text[cursor...]
        return result
    }
}
