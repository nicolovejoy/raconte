import Foundation

/// One place in a transcript where the find string stands as a whole word.
struct ReplacementHit: Sendable, Equatable, Identifiable {
    /// Ordinal within the text, from 0, in document order.
    let id: Int
    /// Offsets into `text.utf16`.
    let utf16Range: Range<Int>
    /// Up to 40 characters of context, newlines as spaces.
    let before: String
    /// The text as it stands.
    let match: String
    /// Up to 40 characters of context, newlines as spaces.
    let after: String
}

/// Pure whole-word matcher behind Fix a Name. Case-insensitive,
/// diacritic-sensitive. Text that already reads as the replacement is not a hit,
/// so applying a replacement that contains the find string twice is a no-op.
enum ReplacementFinder {
    private static let contextLength = 40

    /// `structured`: the text is a flagged revision's, so its paragraph-start voice tags
    /// (`TextStructure.tagRanges`) are structure, and a match touching one is not a hit.
    /// On unflagged text a tag-like start is ordinary words and matches as such.
    static func hits(in text: String, find: String, replacement: String,
                     structured: Bool = false) -> [ReplacementHit] {
        let needle = find.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }

        let protected = occurrences(of: replacement, in: text)
        let tags = structured ? TextStructure.tagRanges(in: text) : []
        var result: [ReplacementHit] = []
        var cursor = text.startIndex

        while cursor < text.endIndex,
              let range = text.range(of: needle, options: [.caseInsensitive], range: cursor..<text.endIndex) {
            guard isWholeWord(range, in: text),
                  !protected.contains(where: { $0.lowerBound <= range.lowerBound && range.upperBound <= $0.upperBound }),
                  !tags.contains(where: { $0.overlaps(range) })
            else {
                cursor = text.index(after: range.lowerBound)
                continue
            }
            let start = text.utf16.distance(from: text.utf16.startIndex, to: range.lowerBound)
            let length = text.utf16.distance(from: range.lowerBound, to: range.upperBound)
            result.append(ReplacementHit(
                id: result.count,
                utf16Range: start..<(start + length),
                before: context(text[..<range.lowerBound].suffix(contextLength)),
                match: String(text[range]),
                after: context(text[range.upperBound...].prefix(contextLength))))
            cursor = range.upperBound
        }
        return result
    }

    /// Replaces from the last hit backwards so earlier offsets stay valid.
    static func apply(to text: String, hits: [ReplacementHit], replacement: String) -> String {
        guard !hits.isEmpty else { return text }
        var units = Array(text.utf16)
        let insert = Array(replacement.utf16)
        for hit in hits.sorted(by: { $0.utf16Range.lowerBound > $1.utf16Range.lowerBound }) {
            units.replaceSubrange(hit.utf16Range, with: insert)
        }
        return String(decoding: units, as: UTF16.self)
    }

    private static func occurrences(of needle: String, in text: String) -> [Range<String.Index>] {
        guard !needle.isEmpty else { return [] }
        var found: [Range<String.Index>] = []
        var cursor = text.startIndex
        while cursor < text.endIndex,
              let range = text.range(of: needle, range: cursor..<text.endIndex) {
            found.append(range)
            cursor = range.upperBound
        }
        return found
    }

    private static func isWholeWord(_ range: Range<String.Index>, in text: String) -> Bool {
        if range.lowerBound > text.startIndex {
            let previous = text[text.index(before: range.lowerBound)]
            if previous.isLetter || previous.isNumber { return false }
        }
        if range.upperBound < text.endIndex {
            let next = text[range.upperBound]
            if next.isLetter || next.isNumber { return false }
        }
        return true
    }

    private static func context(_ slice: Substring) -> String {
        String(slice.map { $0.isNewline ? " " : $0 })
    }
}
