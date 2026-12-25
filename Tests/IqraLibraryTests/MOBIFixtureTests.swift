import XCTest
import IqraCore
import IqraTestSupport
@testable import IqraLibrary

final class MOBIFixtureTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: dir)
    }

    private func uint(_ data: Data, at offset: Int, size: Int = 4) -> Int {
        data.dropFirst(offset).prefix(size).reduce(0) { $0 << 8 | Int($1) }
    }

    /// Slices records out of the PalmDB offset table.
    private func records(_ file: Data) -> [Data] {
        let count = uint(file, at: 76, size: 2)
        let offsets = (0..<count).map { uint(file, at: 78 + $0 * 8) } + [file.count]
        return (0..<count).map { file.subdata(in: offsets[$0]..<offsets[$0 + 1]) }
    }

    private func text(_ file: Data) -> Data {
        let all = records(file)
        let textRecordCount = uint(all[0], at: 8, size: 2)
        return all[1...textRecordCount].reduce(into: Data()) { $0.append($1) }
    }

    func testDefaultFixtureIsSniffedAsMOBI() throws {
        let url = try MOBIFixture().write(to: dir)
        XCTAssertEqual(try FormatSniffer.sniff(fileURL: url), .recognized(.mobi))
    }

    func testHeaderFieldsLandAtDocumentedOffsets() {
        var fixture = MOBIFixture()
        fixture.encryption = 2
        fixture.version = 8
        fixture.encoding = 1252
        let record0 = records(fixture.data())[0]
        XCTAssertEqual(record0.subdata(in: 16..<20), Data("MOBI".utf8))
        XCTAssertEqual(uint(record0, at: 12, size: 2), 2)
        XCTAssertEqual(uint(record0, at: 36), 8)
        XCTAssertEqual(uint(record0, at: 28), 1252)
        XCTAssertEqual(record0.subdata(in: 248..<252), Data("EXTH".utf8))
    }

    func testTextRecordsConcatenateToTheHTMLWithPagebreaks() throws {
        var fixture = MOBIFixture()
        // Long enough to need more than one 4096-byte text record.
        fixture.chapters[0].bodyHTML = "<p>" + String(repeating: "long ", count: 2000) + "</p>"
        let file = fixture.data()
        XCTAssertGreaterThan(uint(records(file)[0], at: 8, size: 2), 1)
        let html = try XCTUnwrap(String(data: text(file), encoding: .utf8))
        XCTAssertEqual(uint(records(file)[0], at: 4), text(file).count)
        for chapter in fixture.chapters {
            XCTAssertTrue(html.contains(chapter.bodyHTML))
        }
        XCTAssertEqual(html.components(separatedBy: "<mbp:pagebreak").count - 1, fixture.chapters.count)
    }

    func testFileposInGuidePointsAtContentsChapter() throws {
        let body = text(MOBIFixture().data())
        let html = String(decoding: body, as: UTF8.self)
        let marker = try XCTUnwrap(html.range(of: #"title="Table of Contents" filepos="#))
        let digits = html[marker.upperBound...].prefix(10)
        let filepos = try XCTUnwrap(Int(digits))
        let target = String(decoding: body.dropFirst(filepos), as: UTF8.self)
        XCTAssertTrue(target.hasPrefix("<h1>Table of Contents</h1>"), String(target.prefix(60)))
    }

    func testSampleCorpusSkipsWhenFolderMissing() {
        let previous = getenv("IQRA_SAMPLES_DIR").map { String(cString: $0) }
        setenv("IQRA_SAMPLES_DIR", dir.appendingPathComponent("missing").path, 1)
        defer {
            if let previous {
                setenv("IQRA_SAMPLES_DIR", previous, 1)
            } else {
                unsetenv("IQRA_SAMPLES_DIR")
            }
        }
        XCTAssertEqual(SampleCorpus.files(withExtension: "mobi"), [])
        XCTAssertThrowsError(try SampleCorpus.skipUnlessPresent()) { XCTAssertTrue($0 is XCTSkip) }
    }
}
