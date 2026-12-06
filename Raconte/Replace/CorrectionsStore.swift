import Foundation
import os

/// One remembered spelling correction: "when I fix `find`, I mean `replacement`".
struct Correction: Codable, Sendable, Equatable, Identifiable {
    var id: String
    var find: String
    var replacement: String
    var createdAt: Date
    var lastAppliedAt: Date?
}

enum CorrectionsStoreError: Error, Equatable {
    case emptyFind
}

/// The remembered corrections, one JSON array on disk (`AppContainer.correctionsURL`).
///
/// The file is created only by an explicit `remember`; a missing file reads as empty and
/// creates nothing. A file that does not decode is moved aside, never overwritten: the
/// owner typed those corrections once and a later save must not destroy them. Dates are
/// stored as ISO 8601, which has whole-second resolution, so the store truncates every
/// date it is handed and what it returns is exactly what a later read sees.
actor CorrectionsStore {
    private static let log = Logger(subsystem: "org.pianohouseproject.raconte",
                                    category: "corrections")

    private let fileURL: URL
    private var items: [Correction]?

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Newest `createdAt` first.
    func all() -> [Correction] {
        loaded().sorted(by: Self.newestFirst)
    }

    /// Upserts by case-insensitive `find`: an existing entry keeps its `id` and
    /// `createdAt` and takes the new `replacement`. Throws on an empty `find`.
    @discardableResult
    func remember(find: String, replacement: String, now: Date) throws -> Correction {
        let find = find.trimmingCharacters(in: .whitespacesAndNewlines)
        let replacement = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !find.isEmpty else { throw CorrectionsStoreError.emptyFind }
        let now = Self.wholeSeconds(now)

        var next = loaded()
        let made: Correction
        if let index = next.firstIndex(where: { Self.sameFind($0.find, find) }) {
            next[index].replacement = replacement
            made = next[index]
        } else {
            made = Correction(id: ULID.make(now: now), find: find, replacement: replacement,
                              createdAt: now, lastAppliedAt: nil)
            next.append(made)
        }
        try save(next)
        return made
    }

    /// Unknown ids are ignored.
    func markApplied(id: String, now: Date) throws {
        var next = loaded()
        guard let index = next.firstIndex(where: { $0.id == id }) else { return }
        next[index].lastAppliedAt = Self.wholeSeconds(now)
        try save(next)
    }

    /// Unknown ids are ignored.
    func forget(id: String) throws {
        let current = loaded()
        let next = current.filter { $0.id != id }
        guard next.count != current.count else { return }
        try save(next)
    }

    // MARK: - Disk

    private func loaded() -> [Correction] {
        if let items { return items }
        let read = readFromDisk()
        items = read
        return read
    }

    private func readFromDisk() -> [Correction] {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        } catch {
            moveAsideCorruptFile()
            return []
        }
        do {
            return try Self.decoder.decode([Correction].self, from: data)
        } catch {
            moveAsideCorruptFile()
            return []
        }
    }

    /// `corrections.corrupt-<unix seconds>.json` beside the file. Logs the fact, never the
    /// contents.
    private func moveAsideCorruptFile() {
        let directory = fileURL.deletingLastPathComponent()
        let stamp = Int(Date().timeIntervalSince1970)
        let fileManager = FileManager.default
        var destination = directory.appendingPathComponent("corrections.corrupt-\(stamp).json")
        var suffix = 1
        while fileManager.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent("corrections.corrupt-\(stamp)-\(suffix).json")
            suffix += 1
        }
        do {
            try fileManager.moveItem(at: fileURL, to: destination)
            Self.log.notice("corrections file did not decode; moved aside to \(destination.lastPathComponent, privacy: .public)")
        } catch {
            Self.log.notice("corrections file did not decode and could not be moved aside")
        }
    }

    /// Writes first, then adopts: a failed write leaves memory matching the disk.
    private func save(_ next: [Correction]) throws {
        let data = try Self.encoder.encode(next)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtomicFile.replace(at: fileURL, writing: data)
        items = next
    }

    // MARK: - Helpers

    private static func newestFirst(_ a: Correction, _ b: Correction) -> Bool {
        a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.id > b.id
    }

    private static func sameFind(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive]) == .orderedSame
    }

    private static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
