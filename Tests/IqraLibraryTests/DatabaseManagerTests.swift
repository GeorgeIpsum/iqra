import XCTest
import GRDB
@testable import IqraLibrary

final class DatabaseManagerTests: XCTestCase {
    func testMigrationCreatesFullSchema() throws {
        let dbm = try DatabaseManager.inMemory()
        try dbm.writer.read { db in
            for table in ["book", "contributor", "book_contributor", "series", "tag", "book_tag",
                          "identifier", "format", "format_local", "collection", "collection_book",
                          "field_lock", "reading_state", "annotation", "import_item", "apply_sequence"] {
                XCTAssertTrue(try db.tableExists(table), "missing table \(table)")
            }
            // FTS table lives in the attached "fts" schema
            let n = try Int.fetchOne(db, sql:
                "SELECT count(*) FROM fts.sqlite_master WHERE name = 'book_fts'")
            XCTAssertEqual(n, 1)
        }
    }

    /// Libraries from before M6 hold identifiers as each importer wrote them: hyphens kept,
    /// and every unlabelled EPUB identifier filed as a uuid.
    func testV2RewritesStoredIdentifiers() throws {
        let ftsURL = FileManager.default.temporaryDirectory.appendingPathComponent("fts-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: ftsURL) }
        var config = Configuration()
        config.prepareDatabase { try $0.execute(sql: "ATTACH DATABASE ? AS fts", arguments: [ftsURL.path]) }
        let queue = try DatabaseQueue(configuration: config)
        try DatabaseManager.migrator.migrate(queue, upTo: "v1")

        let stored: [(book: String, type: String, value: String)] = [
            ("one", "uuid", "9781003410126"), ("one", "isbn", "978-1-003-41012-6"),
            ("one", "uuid", "urn:uuid:6F9619FF-8B86-D011-B42D-00C04FC964FF"), ("one", "uuid", "com.example.x"),
            ("two", "isbn", "9781003410126"),
        ]
        try queue.write { db in
            for book in ["one", "two"] {
                try db.execute(sql: """
                    INSERT INTO book (id, title, titleSort, addedAt, applySeq) VALUES (?, ?, ?, ?, 1)
                    """, arguments: [book, book, book, Date()])
            }
            for (index, row) in stored.enumerated() {
                try db.execute(sql: "INSERT INTO identifier (id, bookId, type, value) VALUES (?, ?, ?, ?)",
                               arguments: ["\(index)", row.book, row.type, row.value])
            }
        }

        try DatabaseManager.migrator.migrate(queue)

        let (rows, books) = try queue.read { db in
            (try Row.fetchAll(db, sql: "SELECT bookId, type, value FROM identifier ORDER BY bookId, type, value")
                .map { "\($0["bookId"] as String) \($0["type"] as String) \($0["value"] as String)" },
             try Int.fetchOne(db, sql: "SELECT count(*) FROM book")!)
        }
        XCTAssertEqual(rows, [
            "one isbn 9781003410126", "one other com.example.x",
            "one uuid 6f9619ff-8b86-d011-b42d-00c04fc964ff", "two isbn 9781003410126",
        ])
        XCTAssertEqual(books, 2)
    }

    func testApplySequenceIsMonotonic() throws {
        let dbm = try DatabaseManager.inMemory()
        let (a, b) = try dbm.writer.write { db in
            (try dbm.nextApplySequence(db), try dbm.nextApplySequence(db))
        }
        XCTAssertEqual(b, a + 1)
    }
}
