import Foundation

/// Builds small synthetic MOBI 6 files (PalmDB container, stored text records).
public struct MOBIFixture {
    public struct Chapter {
        public var title: String
        public var bodyHTML: String

        public init(title: String, bodyHTML: String) {
            self.title = title
            self.bodyHTML = bodyHTML
        }
    }

    public var palmName = "Fixture_Book"          // PalmDB name, ≤31 bytes
    public var fullName: String? = "Fixture Book" // MOBI header full-name field; nil = length 0
    public var updatedTitle: String? = nil        // EXTH 503
    public var authors: [String] = ["Ada Author"] // one EXTH 100 each
    public var publisher: String? = nil           // EXTH 101
    public var bookDescription: String? = nil     // EXTH 103
    public var isbn: String? = nil                // EXTH 104
    public var source: String? = nil              // EXTH 112
    public var asin: String? = nil                // EXTH 113
    public var exthLanguage: String? = nil        // EXTH 524
    public var localeLanguage: UInt8 = 9          // MOBI header byte 95; 9 = English
    public var encoding: UInt32 = 65001           // or 1252; strings and text encoded accordingly
    public var compression: UInt16 = 1
    public var encryption: UInt16 = 0
    public var version: UInt32 = 6
    public var includeEXTH = true
    public var kf8Boundary: UInt32? = nil         // EXTH 121, raw value written as given
    public var cover: Data? = nil                 // appended as an image record
    public var coverViaEXTH201 = true             // false → cover record exists but no EXTH 201
    public var thumbnail: Data? = nil             // second image record, EXTH 202
    public var extraImages: [Data] = []           // further image records, no EXTH entry
    public var chapters: [Chapter] = [
        .init(title: "One", bodyHTML: "<p>first needle here</p>"),
        .init(title: "Two", bodyHTML: "<p>second needle there, and a needle again</p>"),
    ]
    public var includeGuideTOC = true
    public var rawEXTHOverride: Data? = nil       // replaces the whole EXTH block, for hostile cases

    public init() {}

    private static let textRecordSize = 4096
    private static let mobiHeaderLength = 232
    private static let pagebreak = "<mbp:pagebreak/>"

    @discardableResult
    public func write(to dir: URL, name: String = "fixture.mobi") throws -> URL {
        let url = dir.appendingPathComponent(name)
        try data().write(to: url)
        return url
    }

    public func data() -> Data {
        let text = textData()
        let textRecords = stride(from: 0, to: text.count, by: Self.textRecordSize).map {
            text.subdata(in: $0..<min($0 + Self.textRecordSize, text.count))
        }
        let images = [cover, thumbnail].compactMap { $0 } + extraImages
        let header = record0(textLength: text.count, textRecordCount: textRecords.count)
        return palmDB(records: [header] + textRecords + images)
    }

    private func encoded(_ string: String) -> Data {
        let stringEncoding: String.Encoding = encoding == 1252 ? .windowsCP1252 : .utf8
        return string.data(using: stringEncoding, allowLossyConversion: true)!
    }

    private func palmDB(records: [Data]) -> Data {
        var out = Data(palmName.utf8.prefix(31))
        out.append(Data(count: 60 - out.count)) // NUL-padded name, then unused dates/attributes
        out.append(Data("BOOKMOBI".utf8))
        out.append(Data(count: 76 - out.count))
        out.appendBigEndian(UInt16(records.count))

        var offset = 78 + 8 * records.count + 2
        for (index, record) in records.enumerated() {
            out.appendBigEndian(UInt32(offset))
            out.appendBigEndian(UInt32(index)) // attributes byte 0 + 3-byte unique id
            offset += record.count
        }
        out.append(Data(count: 2))
        for record in records { out.append(record) }
        return out
    }

    private func record0(textLength: Int, textRecordCount: Int) -> Data {
        let exth = includeEXTH ? (rawEXTHOverride ?? exthBlock()) : Data()
        let name = fullName.map(encoded) ?? Data()

        var header = Data(count: 16 + Self.mobiHeaderLength)
        header.put(compression, at: 0)
        header.put(UInt32(textLength), at: 4)
        header.put(UInt16(textRecordCount), at: 8)
        header.put(UInt16(Self.textRecordSize), at: 10)
        header.put(encryption, at: 12)
        header.replaceSubrange(16..<20, with: Data("MOBI".utf8))
        header.put(UInt32(Self.mobiHeaderLength), at: 20)
        header.put(UInt32(2), at: 24) // type: book
        header.put(encoding, at: 28)
        header.put(version, at: 36)
        header.put(UInt32(header.count + exth.count), at: 84)
        header.put(UInt32(name.count), at: 88)
        header[95] = localeLanguage
        header.put(UInt32(1 + textRecordCount), at: 108) // first image record
        header.put(UInt32.max, at: 112) // no HUFF/CDIC
        header.put(UInt32(includeEXTH ? 0x40 : 0), at: 128)
        header.put(UInt32(0), at: 240) // no trailing entries
        header.put(UInt32.max, at: 244) // no INDX

        var record = header + exth + name
        record.append(Data(count: 4 - record.count % 4)) // at least one NUL after the name
        return record
    }

    private func exthBlock() -> Data {
        var records: [(UInt32, Data)] = []
        func add(_ type: UInt32, _ string: String?) {
            if let string { records.append((type, encoded(string))) }
        }
        func add(_ type: UInt32, _ value: UInt32?) {
            guard let value else { return }
            var data = Data()
            data.appendBigEndian(value)
            records.append((type, data))
        }
        for author in authors { add(100, author) }
        add(101, publisher)
        add(103, bookDescription)
        add(104, isbn)
        add(112, source)
        add(113, asin)
        add(121, kf8Boundary)
        // EXTH 201/202 are offsets from the first image record.
        if cover != nil, coverViaEXTH201 { add(201, UInt32(0)) }
        if thumbnail != nil { add(202, UInt32(cover == nil ? 0 : 1)) }
        add(503, updatedTitle)
        add(524, exthLanguage)

        var body = Data()
        for (type, data) in records {
            body.appendBigEndian(type)
            body.appendBigEndian(UInt32(8 + data.count))
            body.append(data)
        }
        var block = Data("EXTH".utf8)
        block.appendBigEndian(UInt32(12 + body.count))
        block.appendBigEndian(UInt32(records.count))
        block.append(body)
        block.append(Data(count: (4 - block.count % 4) % 4))
        return block
    }

    /// The single HTML document. `filepos` values are byte offsets into the encoded
    /// result, written 10 digits wide so filling them in does not move anything.
    private func textData() -> Data {
        func filepos(_ offset: Int) -> String { String(format: "%010d", offset) }

        func build(tocOffset: Int, chapterOffsets: [Int]) -> (Data, tocOffset: Int, chapterOffsets: [Int]) {
            var head = "<html><head>"
            if includeGuideTOC {
                head += "<guide><reference type=\"toc\" title=\"Table of Contents\" "
                    + "filepos=\(filepos(tocOffset)) /></guide>"
            }
            var out = encoded(head + "</head><body>")
            var starts: [Int] = []
            for (index, chapter) in chapters.enumerated() {
                if index > 0 { out.append(encoded(Self.pagebreak)) }
                starts.append(out.count)
                out.append(encoded(chapter.bodyHTML))
            }
            var contentsStart = 0
            if includeGuideTOC {
                out.append(encoded(Self.pagebreak))
                contentsStart = out.count
                var contents = "<h1>Table of Contents</h1>"
                for (chapter, offset) in zip(chapters, chapterOffsets) {
                    contents += "<p><a filepos=\(filepos(offset))>\(chapter.title)</a></p>"
                }
                out.append(encoded(contents))
            }
            out.append(encoded("</body></html>"))
            return (out, contentsStart, starts)
        }

        // First pass measures the offsets, second pass writes them.
        let measured = build(tocOffset: 0, chapterOffsets: chapters.map { _ in 0 })
        return build(tocOffset: measured.tocOffset, chapterOffsets: measured.chapterOffsets).0
    }
}

private extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    mutating func put<T: FixedWidthInteger>(_ value: T, at offset: Int) {
        Swift.withUnsafeBytes(of: value.bigEndian) {
            replaceSubrange(offset..<offset + $0.count, with: $0)
        }
    }
}
