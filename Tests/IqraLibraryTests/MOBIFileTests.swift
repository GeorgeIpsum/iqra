import XCTest
import IqraTestSupport
@testable import IqraLibrary

final class MOBIFileTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: dir)
    }

    private func open(_ data: Data) throws -> MOBIFile {
        let url = dir.appendingPathComponent("\(UUID().uuidString).mobi")
        try data.write(to: url)
        return try MOBIFile.open(url)
    }

    private func open(_ fixture: MOBIFixture) throws -> MOBIFile {
        try open(fixture.data())
    }

    private func strings(_ values: [Data]?) -> [String] {
        (values ?? []).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Position of record `index`'s entry in the PalmDB offset table.
    private func offsetEntry(_ index: Int) -> Int { 78 + 8 * index }

    private func patched(_ data: Data, at offset: Int, with bytes: [UInt8]) -> Data {
        var data = data
        data.replaceSubrange(offset..<offset + bytes.count, with: bytes)
        return data
    }

    private func bigEndian(_ value: UInt32) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }

    func testReadsDefaultFixture() throws {
        let file = try open(MOBIFixture())
        XCTAssertEqual(file.palmName, "Fixture_Book")
        XCTAssertEqual(file.primary.compression, 1)
        XCTAssertEqual(file.primary.encryption, 0)
        XCTAssertEqual(file.primary.encoding, .utf8)
        XCTAssertEqual(file.primary.version, 6)
        XCTAssertEqual(file.primary.fullName, "Fixture Book")
        XCTAssertEqual(file.primary.localeLanguage, 9)
        XCTAssertEqual(file.primary.firstImageIndex, 2)
        XCTAssertTrue(file.primary.hasEXTH)
        XCTAssertEqual(file.primary.exth[100], [Data("Ada Author".utf8)])
        XCTAssertNil(file.kf8)
    }

    func testMultipleAuthorsKeepFileOrder() throws {
        var fixture = MOBIFixture()
        fixture.authors = ["B", "A"]
        XCTAssertEqual(strings(try open(fixture).primary.exth[100]), ["B", "A"])
    }

    func testCP1252FullNameDecodes() throws {
        var fixture = MOBIFixture()
        fixture.encoding = 1252
        fixture.fullName = "Les Misérables"
        let file = try open(fixture)
        XCTAssertEqual(file.primary.encoding, .windowsCP1252)
        XCTAssertEqual(file.primary.fullName, "Les Misérables")
    }

    func testCorruptCases() throws {
        var fixture = MOBIFixture()
        fixture.cover = Data("image".utf8) // a third record, so record 2 has an offset to patch
        let valid = fixture.data()
        func offset(of index: Int) -> UInt32 {
            valid.dropFirst(offsetEntry(index)).prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
        }
        let record0 = Int(offset(of: 0))
        let record1Offset = offset(of: 1)
        let cases: [(String, Data)] = [
            ("random bytes", Data((0..<40).map { _ in UInt8.random(in: .min ... .max) })),
            ("truncated", valid.prefix(100)),
            ("offset past end", patched(valid, at: offsetEntry(1), with: bigEndian(0xFFFF_FFF0))),
            ("decreasing offsets", patched(valid, at: offsetEntry(2), with: bigEndian(record1Offset - 1))),
            ("zero records", patched(valid, at: 76, with: [0, 0])),
            ("offset table past end", patched(valid, at: 76, with: [0xFF, 0xFF])),
            ("no MOBI magic", patched(valid, at: record0 + 16, with: Array("XXXX".utf8))),
            ("MOBI header past record 0", patched(valid, at: record0 + 20, with: bigEndian(.max))),
        ]
        for (name, data) in cases {
            XCTAssertThrowsError(try open(data), name) {
                XCTAssertEqual($0 as? MOBIFile.ParseError, .corrupt, name)
            }
        }
    }

    func testHostileEXTHDegradesWithoutThrowing() throws {
        var exth = Data("EXTH".utf8)
        exth.append(contentsOf: bigEndian(1_000_000)) // block length
        exth.append(contentsOf: bigEndian(50_000))    // record count
        exth.append(contentsOf: bigEndian(100))
        exth.append(contentsOf: bigEndian(8 + 3))
        exth.append(contentsOf: "Ada".utf8)
        exth.append(contentsOf: bigEndian(100))
        exth.append(contentsOf: bigEndian(4))         // shorter than its own header
        var fixture = MOBIFixture()
        fixture.rawEXTHOverride = exth
        let file = try open(fixture)
        XCTAssertEqual(file.primary.exth[100]?.count, 1)
        XCTAssertEqual(strings(file.primary.exth[100]), ["Ada"])
    }

    func testEXTHRecordRunningPastRecordZeroEndsParsing() throws {
        var exth = Data("EXTH".utf8)
        exth.append(contentsOf: bigEndian(32))
        exth.append(contentsOf: bigEndian(2))
        exth.append(contentsOf: bigEndian(100))
        exth.append(contentsOf: bigEndian(8 + 3))
        exth.append(contentsOf: "Ada".utf8)
        exth.append(contentsOf: bigEndian(100))
        exth.append(contentsOf: bigEndian(.max))
        var fixture = MOBIFixture()
        fixture.rawEXTHOverride = exth
        XCTAssertEqual(try open(fixture).primary.exth[100]?.count, 1)
    }

    func testWrongMagicIsCorrupt() {
        let data = patched(MOBIFixture().data(), at: 60, with: Array("TEXtREAd".utf8))
        XCTAssertThrowsError(try open(data)) {
            XCTAssertEqual($0 as? MOBIFile.ParseError, .corrupt)
        }
    }

    func testLastRecordOffsetPastEndOfFileIsCorrupt() {
        var fixture = MOBIFixture()
        fixture.cover = Data("image".utf8) // records 0...2
        let valid = fixture.data()
        let data = patched(valid, at: offsetEntry(2), with: bigEndian(UInt32(valid.count + 1)))
        XCTAssertThrowsError(try open(data)) {
            XCTAssertEqual($0 as? MOBIFile.ParseError, .corrupt)
        }
    }

    func testOffsetTableRunningPastEndOfFileIsCorrupt() {
        var fixture = MOBIFixture()
        fixture.cover = Data("image".utf8) // records 0...2
        // Cut after the third entry's offset field, leaving its other four bytes missing.
        let length = offsetEntry(2) + 4
        var data = fixture.data().prefix(length)
        // Record 0 is laid over the file's start so that only the table itself is wrong.
        data = patched(data, at: 16, with: Array("MOBI".utf8) + bigEndian(4))
        data = patched(data, at: offsetEntry(0), with: bigEndian(0))
        data = patched(data, at: offsetEntry(1), with: bigEndian(UInt32(length)))
        data = patched(data, at: offsetEntry(2), with: bigEndian(UInt32(length)))
        XCTAssertThrowsError(try open(data)) {
            XCTAssertEqual($0 as? MOBIFile.ParseError, .corrupt)
        }
    }

    func testKF8BoundaryIgnoredWhenInvalid() throws {
        // 9_999 is out of range, 0xFFFFFFFF means "none", 1 is a text record.
        for boundary: UInt32 in [9_999, 0xFFFF_FFFF, 1] {
            var fixture = MOBIFixture()
            fixture.kf8Boundary = boundary
            XCTAssertNil(try open(fixture).kf8, "boundary \(boundary)")
        }
    }

    func testKF8HeaderReadAtBoundary() throws {
        var second = MOBIFixture()
        second.version = 8
        second.fullName = "KF8 Half"
        var fixture = MOBIFixture()
        fixture.cover = try XCTUnwrap(open(second).record(0)) // lands after the one text record
        fixture.kf8Boundary = 2
        let file = try open(fixture)
        XCTAssertEqual(file.primary.version, 6)
        XCTAssertEqual(file.kf8?.version, 8)
        XCTAssertEqual(file.kf8?.fullName, "KF8 Half")

        fixture.version = 8 // a pure KF8 file never follows the boundary
        XCTAssertNil(try open(fixture).kf8)
    }

    func testRecordAccessorIsBoundsChecked() throws {
        let file = try open(MOBIFixture())
        XCTAssertNil(file.record(-1))
        XCTAssertNil(file.record(file.recordCount))
        XCTAssertNotNil(file.record(0))
    }
}
