import XCTest
@testable import Raconte

/// Remembered corrections: one JSON file, every test over a fresh temp directory.
final class CorrectionsStoreTests: XCTestCase {

    private var dir: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("RaconteCorrections-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var fileURL: URL { AppContainer.correctionsURL(containerRoot: dir) }

    private func siblings() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    }

    func testCorrectionsURLIsBesideCaptures() {
        XCTAssertEqual(fileURL.lastPathComponent, "corrections.json")
        XCTAssertEqual(fileURL.deletingLastPathComponent().path, dir.path)
    }

    func testMissingFileIsEmptyAndCreatesNothing() async throws {
        let store = CorrectionsStore(fileURL: fileURL)
        let all = await store.all()
        XCTAssertEqual(all, [])
        XCTAssertEqual(try siblings(), [])
    }

    func testRememberPersistsAcrossInstances() async throws {
        let first = CorrectionsStore(fileURL: fileURL)
        try await first.remember(find: "Elen", replacement: "Ellen", now: t0)
        let second = CorrectionsStore(fileURL: fileURL)
        let all = await second.all()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.find, "Elen")
        XCTAssertEqual(all.first?.replacement, "Ellen")
        XCTAssertEqual(all.first?.createdAt, t0)
        XCTAssertTrue(ULID.isWellFormed(all.first?.id ?? ""))
    }

    func testRememberUpsertsByCaseInsensitiveFind() async throws {
        let store = CorrectionsStore(fileURL: fileURL)
        let original = try await store.remember(find: "Elen", replacement: "Ellen", now: t0)
        let later = t0.addingTimeInterval(60)
        try await store.remember(find: "elen", replacement: "Ellyn", now: later)
        let all = await store.all()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.replacement, "Ellyn")
        XCTAssertEqual(all.first?.id, original.id)
        XCTAssertEqual(all.first?.createdAt, t0)
    }

    func testRememberTrimsBothStrings() async throws {
        let store = CorrectionsStore(fileURL: fileURL)
        let made = try await store.remember(find: "  Elen \n", replacement: " Ellen ", now: t0)
        XCTAssertEqual(made.find, "Elen")
        XCTAssertEqual(made.replacement, "Ellen")
    }

    func testTwoCorrectionsNewestFirst() async throws {
        let store = CorrectionsStore(fileURL: fileURL)
        let a = try await store.remember(find: "Elen", replacement: "Ellen", now: t0)
        let b = try await store.remember(find: "Jon", replacement: "John", now: t0.addingTimeInterval(1))
        let ids = await store.all().map(\.id)
        XCTAssertEqual(ids, [b.id, a.id])
    }

    func testEmptyFindThrowsAndWritesNothing() async throws {
        let store = CorrectionsStore(fileURL: fileURL)
        do {
            try await store.remember(find: "  \n", replacement: "x", now: t0)
            XCTFail("an empty find must throw")
        } catch {}
        let all = await store.all()
        XCTAssertEqual(all, [])
        XCTAssertEqual(try siblings(), [])
    }

    func testMarkAppliedSetsDate() async throws {
        let store = CorrectionsStore(fileURL: fileURL)
        let made = try await store.remember(find: "Elen", replacement: "Ellen", now: t0)
        let applied = t0.addingTimeInterval(500)
        try await store.markApplied(id: made.id, now: applied)
        let reread = await CorrectionsStore(fileURL: fileURL).all()
        XCTAssertEqual(reread.first?.lastAppliedAt, applied)
    }

    func testForgetRemovesOnlyThatOne() async throws {
        let store = CorrectionsStore(fileURL: fileURL)
        let a = try await store.remember(find: "Elen", replacement: "Ellen", now: t0)
        let b = try await store.remember(find: "Jon", replacement: "John", now: t0.addingTimeInterval(1))
        try await store.forget(id: a.id)
        let reread = await CorrectionsStore(fileURL: fileURL).all()
        XCTAssertEqual(reread.map(\.id), [b.id])
    }

    func testCorruptFileIsMovedAsideNotOverwritten() async throws {
        try Data("not json".utf8).write(to: fileURL)
        let store = CorrectionsStore(fileURL: fileURL)
        let all = await store.all()
        XCTAssertEqual(all, [])
        func corruptCopies() throws -> [String] {
            try siblings().filter { $0.hasPrefix("corrections.corrupt-") }
        }
        XCTAssertEqual(try corruptCopies().count, 1)
        let copy = dir.appendingPathComponent(try XCTUnwrap(try corruptCopies().first))
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "not json")

        try await store.remember(find: "Elen", replacement: "Ellen", now: t0)
        XCTAssertEqual(try corruptCopies().count, 1)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "not json")
        let reread = await CorrectionsStore(fileURL: fileURL).all()
        XCTAssertEqual(reread.count, 1)
    }
}
