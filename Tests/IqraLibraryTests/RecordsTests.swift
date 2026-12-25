import XCTest
import IqraCore
@testable import IqraLibrary

final class RecordsTests: XCTestCase {
    func makeMetadata() -> ExtractedMetadata {
        ExtractedMetadata(
            title: "The Dispossessed", titleSort: makeTitleSort("The Dispossessed", language: "en"),
            language: "en", publisher: "Harper", bookDescription: "An ambiguous utopia.",
            contributors: [Contributor(name: "Ursula K. Le Guin", sortName: "Le Guin, Ursula K.", role: .author)],
            identifiers: [BookIdentifier(type: "isbn", value: "9780060512750")]
        )
    }

    func testInsertBookRoundTrip() throws {
        let dbm = try DatabaseManager.inMemory()
        let store = LibraryStore(dbm: dbm)
        let bookID = UUID(), formatID = UUID()
        try store.insertBook(metadata: makeMetadata(), formatType: .epub,
                             originalFileName: "dispossessed.epub", byteSize: 1234,
                             contentHash: "abc123", bookID: bookID, formatID: formatID)

        let book = try XCTUnwrap(store.fetchBook(bookID))
        XCTAssertEqual(book.title, "The Dispossessed")
        XCTAssertEqual(book.titleSort, "Dispossessed, The")
        XCTAssertGreaterThan(book.applySeq, 0)

        let formats = try store.fetchFormats(bookID: bookID)
        XCTAssertEqual(formats.map(\.contentHash), ["abc123"])
        XCTAssertEqual(try store.fetchAuthors(bookID: bookID), ["Ursula K. Le Guin"])
    }

    func testUserMessages() {
        func message(_ status: String, _ rejection: String? = nil) -> String {
            ImportItemRecord(id: "1", sourceBookmark: nil, sourceDisplayPath: "/a.epub", status: status,
                             rejection: rejection, message: nil, attemptCount: 1, createdAt: Date(),
                             updatedAt: Date(), bookId: nil).userMessage
        }
        XCTAssertEqual(message("quarantined", "drmProtected"), "Protected by DRM, so iqra can't open it.")
        XCTAssertEqual(message("quarantined", "unsupportedFormat"), "iqra doesn't support this kind of file.")
        XCTAssertEqual(message("quarantined", "corruptContainer"), "The file is damaged or can't be read.")
        XCTAssertEqual(message("failed"), "The import didn't finish. Try importing it again.")
        XCTAssertEqual(message("pending"),
                       "Waiting for your answer about a possible duplicate. Import it again to choose.")
        XCTAssertEqual(message("quarantined", "somethingNew"), "The import didn't finish. Try importing it again.")
    }

    func testContributorsAreDeduplicatedAcrossBooks() throws {
        let dbm = try DatabaseManager.inMemory()
        let store = LibraryStore(dbm: dbm)
        try store.insertBook(metadata: makeMetadata(), formatType: .epub, originalFileName: "a.epub",
                             byteSize: 1, contentHash: "h1", bookID: UUID(), formatID: UUID())
        try store.insertBook(metadata: makeMetadata(), formatType: .epub, originalFileName: "b.epub",
                             byteSize: 2, contentHash: "h2", bookID: UUID(), formatID: UUID())
        let count = try dbm.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM contributor")!
        }
        XCTAssertEqual(count, 1)
    }
}
