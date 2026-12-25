import XCTest
import IqraCore
import GRDB
import IqraTestSupport
@testable import IqraLibrary

final class MOBIImportTests: XCTestCase {
    var dir: URL!
    var dbm: DatabaseManager!
    var store: LibraryStore!
    var paths: LibraryPaths!
    var caches: LibraryPaths.Caches!
    var pipeline: ImportPipeline!

    private let isbn = "9780060512750"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        dbm = try DatabaseManager.inMemory()
        store = LibraryStore(dbm: dbm)
        paths = LibraryPaths(root: dir.appendingPathComponent("lib"))
        caches = LibraryPaths.Caches(root: dir.appendingPathComponent("caches"))
        pipeline = ImportPipeline(store: store, dbm: dbm, paths: paths, caches: caches)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: dir)
    }

    private func bookCount() throws -> Int {
        try dbm.writer.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM book")! }
    }

    /// Two files for the same work: identical headers apart from what `configure` sets,
    /// different chapter bodies so the content hashes differ.
    private func makeEditions(configure: (inout MOBIFixture) -> Void) throws -> (URL, URL) {
        var first = MOBIFixture()
        configure(&first)
        var second = first
        second.chapters = [.init(title: "One", bodyHTML: "<p>a revised edition</p>")]
        return (try first.write(to: dir, name: "first.mobi"),
                try second.write(to: dir, name: "second.azw3"))
    }

    func testMOBIImportsWithMetadataCoverAndManagedCopy() throws {
        var fixture = MOBIFixture()
        fixture.cover = Fixtures.tinyJPEG()
        let url = try fixture.write(to: dir, name: "book.azw3")
        guard case let .imported(bookID) = try pipeline.importFile(at: url) else {
            return XCTFail("expected imported")
        }
        let book = try XCTUnwrap(store.fetchBook(bookID))
        XCTAssertEqual(book.title, "Fixture Book")

        let formats = try store.fetchFormats(bookID: bookID)
        XCTAssertEqual(formats.count, 1)
        let format = try XCTUnwrap(formats.first)
        XCTAssertEqual(format.formatType, "mobi")
        XCTAssertEqual(format.originalFileName, "book.azw3")
        let formatURL = paths.formatFile(bookID: bookID, formatID: UUID(uuidString: format.id)!, type: .mobi)
        XCTAssertTrue(FileManager.default.fileExists(atPath: formatURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.cover(bookID: bookID).path))
        XCTAssertEqual(try store.openableFormat(bookID: bookID)?.id, format.id)
    }

    func testDRMMOBIIsQuarantined() throws {
        var fixture = MOBIFixture()
        fixture.encryption = 2
        let url = try fixture.write(to: dir)
        XCTAssertEqual(try pipeline.importFile(at: url), .quarantined(.drmProtected))
        XCTAssertEqual(try bookCount(), 0)
        let item = try XCTUnwrap(store.recoveryItems().first { $0.sourceDisplayPath == url.path })
        XCTAssertEqual(item.rejection, ImportRejection.drmProtected.rawValue)
    }

    func testCorruptMOBIIsQuarantined() throws {
        let url = dir.appendingPathComponent("truncated.mobi")
        try MOBIFixture().data().prefix(200).write(to: url)
        XCTAssertEqual(try pipeline.importFile(at: url), .quarantined(.corruptContainer))
        XCTAssertEqual(try bookCount(), 0)
    }

    func testTwoEditionsWithSameISBNAskToAttach() throws {
        let (first, second) = try makeEditions { $0.isbn = isbn }
        guard case let .imported(bookID) = try pipeline.importFile(at: first) else {
            return XCTFail("expected imported")
        }
        XCTAssertEqual(try pipeline.importFile(at: second), .needsUserDecision(existingBookID: bookID))
        XCTAssertEqual(try bookCount(), 1)

        guard case let .attached(attachedBookID, _) =
            try pipeline.importFile(at: second, resolution: .attach(toBook: bookID)) else {
            return XCTFail("expected attached")
        }
        XCTAssertEqual(attachedBookID, bookID)
        XCTAssertEqual(try store.fetchFormats(bookID: bookID).map(\.formatType), ["mobi", "mobi"])
    }

    func testTwoEditionsWithoutISBNImportAsTwoBooks() throws {
        let uuid = "0f8fad5b-d9cb-469f-a165-70867728950e"
        let (first, second) = try makeEditions { $0.source = "calibre:\(uuid)" }
        guard case let .imported(firstID) = try pipeline.importFile(at: first),
              case let .imported(secondID) = try pipeline.importFile(at: second) else {
            return XCTFail("expected two imports without a prompt")
        }
        XCTAssertNotEqual(firstID, secondID)
        // Both books really carry the shared uuid; it just never matches.
        let sharing = try dbm.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM identifier WHERE type = 'uuid' AND value = ?",
                             arguments: [uuid])!
        }
        XCTAssertEqual(sharing, 2)
    }

    func testUUIDsMatchWhenChosen() throws {
        let (first, second) = try makeEditions { $0.source = "calibre:0F8FAD5B-D9CB-469F-A165-70867728950E" }
        guard case let .imported(bookID) = try pipeline.importFile(at: first, matching: .isbnOrUUID) else {
            return XCTFail("expected imported")
        }
        XCTAssertEqual(try pipeline.importFile(at: second, matching: .isbnOrUUID),
                       .needsUserDecision(existingBookID: bookID))
    }

    func testEPUBAndMOBISharingAnISBNAsk() throws {
        let epub = try Fixtures.makeEPUB(title: "One", author: "A", isbn: "978-0-306-40615-7", dir: dir)
        var fixture = MOBIFixture()
        fixture.isbn = "0306406152"
        guard case let .imported(bookID) = try pipeline.importFile(at: epub) else {
            return XCTFail("expected imported")
        }
        XCTAssertEqual(try pipeline.importFile(at: fixture.write(to: dir)),
                       .needsUserDecision(existingBookID: bookID))
    }

    func testOtherIdentifiersNeverMatch() throws {
        for title in ["One", "Two"] {
            let epub = try Fixtures.makeEPUB(
                title: title, author: "A", isbn: nil,
                identifiersXML: #"<dc:identifier id="uid">com.example.same</dc:identifier>"#, dir: dir)
            guard case .imported = try pipeline.importFile(at: epub, matching: .isbnOrUUID) else {
                return XCTFail("\(title) should import without a prompt")
            }
        }
    }

    func testExactDuplicateMOBIIsSkipped() throws {
        let url = try MOBIFixture().write(to: dir)
        guard case let .imported(bookID) = try pipeline.importFile(at: url) else {
            return XCTFail("expected imported")
        }
        let format = try XCTUnwrap(store.fetchFormats(bookID: bookID).first)
        XCTAssertEqual(try pipeline.importFile(at: url),
                       .skippedExactDuplicate(formatID: UUID(uuidString: format.id)!))
        XCTAssertEqual(try bookCount(), 1)
    }

    func testRealSamplesImport() throws {
        try SampleCorpus.skipUnlessPresent()
        let samples = (SampleCorpus.files(withExtension: "azw3") + SampleCorpus.files(withExtension: "mobi"))
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertEqual(samples.count, 8)

        var bookIDs: [UUID] = []
        for sample in samples {
            let name = sample.lastPathComponent
            let result = try pipeline.importFile(at: sample)
            print("sample \(name): \(result)")
            // Both Sway editions carry ISBN 9780316028363, so the second one asks.
            if name == "Sway.mobi" {
                guard case .needsUserDecision = result else {
                    XCTFail("\(name): expected a decision, got \(result)")
                    continue
                }
            } else {
                guard case let .imported(bookID) = result else {
                    XCTFail("\(name): expected imported, got \(result)")
                    continue
                }
                bookIDs.append(bookID)
            }
        }

        XCTAssertEqual(bookIDs.count, 7)
        for bookID in bookIDs {
            let title = try XCTUnwrap(store.fetchBook(bookID)).title
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: caches.thumbnail(bookID: bookID, size: .grid).path), "no thumbnail: \(title)")
        }
    }
}
