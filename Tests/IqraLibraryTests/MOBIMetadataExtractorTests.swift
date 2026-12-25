import XCTest
import IqraCore
import IqraTestSupport
@testable import IqraLibrary

final class MOBIMetadataExtractorTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: dir)
    }

    private func extracted(_ url: URL, file: StaticString = #filePath, line: UInt = #line) throws
        -> (metadata: ExtractedMetadata, cover: Data?) {
        let result = MOBIMetadataExtractor.extract(fileURL: url)
        guard case let .extracted(metadata, cover) = result else {
            XCTFail("\(url.lastPathComponent): \(result)", file: file, line: line)
            throw CocoaError(.fileReadCorruptFile)
        }
        return (metadata, cover)
    }

    private func extracted(_ fixture: MOBIFixture, file: StaticString = #filePath, line: UInt = #line) throws
        -> (metadata: ExtractedMetadata, cover: Data?) {
        try extracted(try fixture.write(to: dir), file: file, line: line)
    }

    private func result(_ fixture: MOBIFixture) throws -> ExtractionResult {
        MOBIMetadataExtractor.extract(fileURL: try fixture.write(to: dir))
    }

    /// A combined file: `kf8`'s header record sits at the boundary (record 2, the
    /// first image record of the MOBI 6 half), followed by `image`.
    private func combined(_ primary: MOBIFixture, kf8: MOBIFixture, image: Data? = nil) throws -> MOBIFixture {
        var primary = primary
        primary.cover = try XCTUnwrap(MOBIFile.open(kf8.write(to: dir, name: "kf8.mobi")).record(0))
        primary.thumbnail = image
        primary.coverViaEXTH201 = false
        primary.kf8Boundary = 2
        return primary
    }

    private func exthBlock(_ records: [(UInt32, Data)]) -> Data {
        func bigEndian(_ value: Int) -> Data {
            withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) }
        }
        var block = Data("EXTH".utf8) + bigEndian(0) + bigEndian(records.count)
        for (type, value) in records {
            block += bigEndian(Int(type)) + bigEndian(8 + value.count) + value
        }
        return block
    }

    func testExtractsFullMetadataAndCover() throws {
        var fixture = MOBIFixture()
        fixture.fullName = "The Fixture"
        fixture.authors = ["Ada Author", "Bo Writer"]
        fixture.publisher = "P"
        fixture.bookDescription = "D"
        fixture.isbn = "978-0-306-40615-7"
        fixture.exthLanguage = "fr"
        fixture.cover = Fixtures.tinyJPEG()

        let (metadata, cover) = try extracted(fixture)
        XCTAssertEqual(metadata.title, "The Fixture")
        XCTAssertEqual(metadata.titleSort, makeTitleSort("The Fixture", language: "fr"))
        XCTAssertEqual(metadata.contributors, ["Ada Author", "Bo Writer"].map {
            Contributor(name: $0, sortName: EPUBMetadataExtractor.makeAuthorSort($0), role: .author)
        })
        XCTAssertEqual(metadata.publisher, "P")
        XCTAssertEqual(metadata.bookDescription, "D")
        XCTAssertEqual(metadata.language, "fr")
        XCTAssertEqual(metadata.identifiers, [BookIdentifier(type: "isbn", value: "9780306406157")])
        XCTAssertEqual(cover, Fixtures.tinyJPEG())
    }

    func testTitleFallbackChain() throws {
        var fixture = MOBIFixture()
        fixture.updatedTitle = "Updated"
        XCTAssertEqual(try extracted(fixture).metadata.title, "Updated")
        fixture.updatedTitle = "   " // blank does not win
        XCTAssertEqual(try extracted(fixture).metadata.title, "Fixture Book")
        fixture.updatedTitle = nil
        XCTAssertEqual(try extracted(fixture).metadata.title, "Fixture Book")
        fixture.fullName = nil
        XCTAssertEqual(try extracted(fixture).metadata.title, "Fixture_Book")
        fixture.palmName = ""
        fixture.includeEXTH = false
        let url = try fixture.write(to: dir, name: "My File.mobi")
        XCTAssertEqual(try extracted(url).metadata.title, "My File")
    }

    func testEntitiesDecodedAndCP1252() throws {
        var fixture = MOBIFixture()
        fixture.encoding = 1252
        fixture.fullName = "Pride &amp; Prejudice"
        fixture.authors = ["Bront&#235;, Charlotte"]
        fixture.publisher = "A &lt; B"
        fixture.bookDescription = " <p>&quot;x&apos; &gt;&#x41;&nbsp;y &amp;lt; &bogus; &#xD800;</p> "
        let metadata = try extracted(fixture).metadata
        XCTAssertEqual(metadata.title, "Pride & Prejudice")
        XCTAssertEqual(metadata.contributors.map(\.name), ["Brontë, Charlotte"])
        XCTAssertEqual(metadata.publisher, "A < B")
        XCTAssertEqual(metadata.bookDescription, "<p>\"x' >A\u{A0}y &lt; &bogus; &#xD800;</p>")

        fixture.fullName = "Les Misérables"
        XCTAssertEqual(try extracted(fixture).metadata.title, "Les Misérables")
    }

    func testLanguageFallsBackToLocaleThenNil() throws {
        var fixture = MOBIFixture()
        fixture.localeLanguage = 12
        XCTAssertEqual(try extracted(fixture).metadata.language, "fr")
        fixture.localeLanguage = 250
        XCTAssertNil(try extracted(fixture).metadata.language)
    }

    func testIdentifierRules() throws {
        func identifiers(_ configure: (inout MOBIFixture) -> Void) throws -> [BookIdentifier] {
            var fixture = MOBIFixture()
            configure(&fixture)
            return try extracted(fixture).metadata.identifiers
        }
        let isbn = BookIdentifier(type: "isbn", value: "9780306406157")
        XCTAssertEqual(try identifiers { $0.isbn = "978-0-306-40615-8" }, [])
        XCTAssertEqual(try identifiers { $0.isbn = "0 8044 2957 x" },
                       [BookIdentifier(type: "isbn", value: "9780804429573")])
        XCTAssertEqual(try identifiers { $0.source = "urn:isbn:0306406152" }, [isbn])
        XCTAssertEqual(try identifiers { $0.source = "calibre:6F9619FF-8B86-D011-B42D-00C04FC964FF" },
                       [BookIdentifier(type: "uuid", value: "6f9619ff-8b86-d011-b42d-00c04fc964ff")])
        XCTAssertEqual(try identifiers { $0.asin = "urn:uuid:6F9619FF-8B86-D011-B42D-00C04FC964FF" },
                       [BookIdentifier(type: "uuid", value: "6f9619ff-8b86-d011-b42d-00c04fc964ff")])
        XCTAssertEqual(try identifiers { $0.asin = "B00EXAMPLE" }, [])
        XCTAssertEqual(try identifiers { $0.isbn = "0-306-40615-2"; $0.source = "urn:isbn:0306406152" },
                       [isbn])
    }

    func testCoverFallbacks() throws {
        var scanned = MOBIFixture()
        scanned.coverViaEXTH201 = false
        scanned.cover = Fixtures.tinyJPEG()
        XCTAssertEqual(try extracted(scanned).cover, Fixtures.tinyJPEG())

        var thumbnail = MOBIFixture()
        thumbnail.cover = Data("not an image".utf8)
        thumbnail.thumbnail = Fixtures.tinyJPEG()
        XCTAssertEqual(try extracted(thumbnail).cover, Fixtures.tinyJPEG())

        let none = try extracted(MOBIFixture())
        XCTAssertNil(none.cover)
    }

    func testHostileCoverOffsetsAreIgnored() throws {
        for offset in [Data([0xFF, 0xFF, 0xFF, 0xFF]), Data([0xFF, 0xFF, 0xFF, 0xFE]), Data([1])] {
            var fixture = MOBIFixture()
            fixture.rawEXTHOverride = exthBlock([(201, offset), (202, offset)])
            fixture.cover = Fixtures.tinyJPEG()
            XCTAssertEqual(try extracted(fixture).cover, Fixtures.tinyJPEG())
        }
    }

    func testOversizedCoverIsSkipped() throws {
        var fixture = MOBIFixture()
        fixture.cover = Fixtures.tinyJPEG()
        let file = try MOBIFile.open(fixture.write(to: dir))
        XCTAssertNil(MOBIMetadataExtractor.cover(in: file, header: file.primary, maxBytes: 10))
        XCTAssertEqual(MOBIMetadataExtractor.cover(in: file, header: file.primary,
                                                   maxBytes: Fixtures.tinyJPEG().count),
                       Fixtures.tinyJPEG())
    }

    func testCombinedFileUsesKF8MetadataAndAbsoluteCoverRecords() throws {
        var kf8 = MOBIFixture()
        kf8.version = 8
        kf8.fullName = "KF8 Half"
        kf8.chapters = [.init(title: "Long", bodyHTML: String(repeating: "x", count: 5000))]
        kf8.rawEXTHOverride = exthBlock([(100, Data("Kay Eff".utf8)), (201, Data([0, 0, 0, 2]))])
        var primary = MOBIFixture()
        primary.extraImages = [Fixtures.largeJPEG()] // record 4: two past the MOBI 6 first image
        let fixture = try combined(primary, kf8: kf8, image: Fixtures.tinyJPEG())
        let file = try MOBIFile.open(fixture.write(to: dir))
        XCTAssertNotEqual(file.kf8?.firstImageIndex, file.primary.firstImageIndex)

        let (metadata, cover) = try extracted(fixture)
        XCTAssertEqual(metadata.title, "KF8 Half")
        XCTAssertEqual(metadata.contributors.map(\.name), ["Kay Eff"])
        XCTAssertEqual(cover, Fixtures.largeJPEG())
    }

    func testThumbnailOffsetBeatsTheScan() throws {
        var fixture = MOBIFixture()
        fixture.cover = Fixtures.tinyJPEG()       // first image: what a scan would find
        fixture.thumbnail = Fixtures.largeJPEG()
        fixture.rawEXTHOverride = exthBlock([(202, Data([0, 0, 0, 1]))])
        XCTAssertEqual(try extracted(fixture).cover, Fixtures.largeJPEG())
    }

    func testHugeISBNTextIsRejectedQuickly() throws {
        var fixture = MOBIFixture()
        fixture.isbn = String(repeating: "7", count: 2_000_000)
        let url = try fixture.write(to: dir)
        let done = expectation(description: "extraction finishes")
        DispatchQueue.global().async {
            let result = MOBIMetadataExtractor.extract(fileURL: url)
            if case let .extracted(metadata, _) = result, metadata.identifiers.isEmpty { done.fulfill() }
        }
        wait(for: [done], timeout: 10)
    }

    func testAuthorsAreCappedPerEXTHType() throws {
        var fixture = MOBIFixture()
        fixture.authors = (0..<5_000).map { "Author \($0)" }
        XCTAssertEqual(try extracted(fixture).metadata.contributors.map(\.name),
                       (0..<64).map { "Author \($0)" })
    }

    func testManyIdentifiersAreCappedAndExtractQuickly() throws {
        var fixture = MOBIFixture()
        fixture.rawEXTHOverride = exthBlock((0..<20_000).map {
            (112, Data("urn:uuid:\(String(format: "00000000-0000-0000-0000-%012d", $0))".utf8))
        })
        let url = try fixture.write(to: dir)
        let done = expectation(description: "extraction finishes")
        DispatchQueue.global().async {
            let result = MOBIMetadataExtractor.extract(fileURL: url)
            if case let .extracted(metadata, _) = result {
                XCTAssertEqual(metadata.identifiers.count, 64)
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 10)
    }

    func testCommaFormAuthorIsItsOwnSortName() throws {
        var fixture = MOBIFixture()
        fixture.authors = [" Brontë, Charlotte ", "Ada Author"]
        XCTAssertEqual(try extracted(fixture).metadata.contributors, [
            Contributor(name: "Brontë, Charlotte", sortName: "Brontë, Charlotte", role: .author),
            Contributor(name: "Ada Author",
                        sortName: EPUBMetadataExtractor.makeAuthorSort("Ada Author"), role: .author),
        ])
    }

    func testRejections() throws {
        for encryption: UInt16 in [1, 2] {
            var fixture = MOBIFixture()
            fixture.encryption = encryption
            XCTAssertEqual(try result(fixture), .rejected(.drmProtected))
        }
        var compression = MOBIFixture()
        compression.compression = 3
        XCTAssertEqual(try result(compression), .rejected(.unsupportedFormat))

        var headerless = MOBIFixture()
        headerless.version = 8
        headerless.includeEXTH = false
        XCTAssertEqual(try result(headerless), .rejected(.unsupportedFormat))

        let junk = dir.appendingPathComponent("junk.mobi")
        try Data((0..<40).map { _ in UInt8.random(in: .min ... .max) }).write(to: junk)
        XCTAssertEqual(MOBIMetadataExtractor.extract(fileURL: junk), .rejected(.corruptContainer))
    }

    func testKF8HeaderIsClassifiedToo() throws {
        var encrypted = MOBIFixture()
        encrypted.version = 8
        encrypted.encryption = 2
        XCTAssertEqual(try result(combined(MOBIFixture(), kf8: encrypted)), .rejected(.drmProtected))

        var compressed = MOBIFixture()
        compressed.version = 8
        compressed.compression = 3
        XCTAssertEqual(try result(combined(MOBIFixture(), kf8: compressed)), .rejected(.unsupportedFormat))

        var headerless = MOBIFixture()
        headerless.version = 8
        headerless.includeEXTH = false
        XCTAssertEqual(try result(combined(MOBIFixture(), kf8: headerless)), .rejected(.unsupportedFormat))
    }

    /// foliate reads a 2-byte EXTH 121 payload as a u16 and any other length as its
    /// first byte, then opens the KF8 half it points at. Import must classify that half.
    func testKF8HeaderBehindShortBoundaryIsClassified() throws {
        var encrypted = MOBIFixture()
        encrypted.version = 8
        encrypted.encryption = 2
        for boundary in [Data([0, 2]), Data([2]), Data([2, 0, 0])] {
            var fixture = try combined(MOBIFixture(), kf8: encrypted)
            fixture.rawEXTHOverride = exthBlock([(121, boundary)])
            XCTAssertEqual(try result(fixture), .rejected(.drmProtected), "\(Array(boundary))")
        }
    }

    func testRealSamplesExtract() throws {
        try SampleCorpus.skipUnlessPresent()
        let files = SampleCorpus.files(withExtension: "mobi") + SampleCorpus.files(withExtension: "azw3")
        XCTAssertFalse(files.isEmpty)
        var swayIdentifiers: [[BookIdentifier]] = []
        for url in files {
            let name = url.lastPathComponent
            let (metadata, cover) = try extracted(url)
            print("sample \(name): title=\(metadata.title) authors=\(metadata.contributors.count) "
                + "identifiers=\(metadata.identifiers.map { "\($0.type):\($0.value)" }) "
                + "cover=\(cover.map { "\($0.count) bytes" } ?? "none")")
            XCTAssertFalse(metadata.title.isEmpty, name)
            XCTAssertFalse(metadata.contributors.isEmpty, name)
            if name.hasPrefix("Sway.") { swayIdentifiers.append(metadata.identifiers) }
            if name == "Alices Adventures in Wonderland.azw3" { XCTAssertNotNil(cover, name) }
        }
        // Each conversion carries its own uuid; the ISBN is what the two share.
        let swayISBNs = swayIdentifiers.map { $0.filter { $0.type == "isbn" } }
        XCTAssertEqual(swayISBNs.count, 2)
        XCTAssertEqual(swayISBNs.first?.count, 1)
        XCTAssertEqual(swayISBNs.first, swayISBNs.last)
    }
}
