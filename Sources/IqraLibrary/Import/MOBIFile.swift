import Foundation

/// The PalmDOC, MOBI and EXTH headers found in one header record.
struct MOBIHeader: Equatable {
    let compression: UInt16
    let encryption: UInt16
    let encoding: String.Encoding        // 65001 → .utf8, anything else → .windowsCP1252
    let version: UInt32
    let fullName: String?                // decoded, nil when length 0 or out of bounds
    let localeLanguage: UInt8
    let firstImageIndex: UInt32
    let hasEXTH: Bool                    // flag bit 0x40 set AND an "EXTH" magic was found
    let exth: [UInt32: [Data]]           // record type → values in file order
}

/// Reads the headers of a PalmDB `BOOKMOBI` file. The input is untrusted, so
/// every read is bounds-checked. It reports what the file says; policy such as
/// DRM classification belongs to the caller.
struct MOBIFile {
    enum ParseError: Error, Equatable { case corrupt }

    let palmName: String
    let recordCount: Int
    let primary: MOBIHeader              // record 0
    let kf8: MOBIHeader?                 // header at the EXTH-121 boundary, when valid

    private let data: Data
    private let recordOffsets: [Int]

    private static let palmHeaderLength = 78
    private static let offsetEntryLength = 8
    private static let exthBoundary: UInt32 = 121

    static func open(_ url: URL) throws -> MOBIFile {
        try MOBIFile(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    private init(data: Data) throws {
        guard data.count >= Self.palmHeaderLength,
              data.bytes(at: 60, count: 8) == Data("BOOKMOBI".utf8),
              let count = data.uint16(at: 76), count > 0 else { throw ParseError.corrupt }

        var offsets: [Int] = []
        for index in 0..<Int(count) {
            let entry = Self.palmHeaderLength + Self.offsetEntryLength * index
            guard data.bytes(at: entry, count: Self.offsetEntryLength) != nil,
                  let raw = data.uint32(at: entry) else { throw ParseError.corrupt }
            let offset = Int(raw)
            guard offset <= data.count, offset >= offsets.last ?? 0 else { throw ParseError.corrupt }
            offsets.append(offset)
        }

        self.data = data
        recordOffsets = offsets
        recordCount = offsets.count
        let name = data.prefix(32).prefix { $0 != 0 }
        palmName = String(decoding: name, as: UTF8.self)

        guard let record0 = Self.record(0, in: data, offsets: offsets),
              let primary = Self.header(in: record0) else { throw ParseError.corrupt }
        self.primary = primary

        if primary.version < 8,
           let value = primary.exth[Self.exthBoundary]?.last,
           let boundary = Self.boundary(value), boundary != .max,
           let record = Self.record(Int(boundary), in: data, offsets: offsets) {
            kf8 = Self.header(in: record)
        } else {
            kf8 = nil
        }
    }

    /// The KF8 boundary as the reader (foliate `getUint`) reads it, so import
    /// classifies the header the reader will open: 4 bytes are a u32, 2 bytes a
    /// u16, any other length its first byte.
    private static func boundary(_ value: Data) -> UInt32? {
        switch value.count {
        case 4: value.uint32(at: 0)
        case 2: value.uint16(at: 0).map(UInt32.init)
        default: value.first.map(UInt32.init)
        }
    }

    /// Absolute record, as a zero-based copy; nil when out of range.
    func record(_ index: Int) -> Data? {
        Self.record(index, in: data, offsets: recordOffsets)
    }

    private static func record(_ index: Int, in data: Data, offsets: [Int]) -> Data? {
        guard offsets.indices.contains(index) else { return nil }
        let end = index + 1 < offsets.count ? offsets[index + 1] : data.count
        return data.bytes(at: offsets[index], count: end - offsets[index])
    }

    /// Nil when the record is not a MOBI header record. Fields the record is too
    /// short to hold take neutral defaults.
    private static func header(in record: Data) -> MOBIHeader? {
        guard record.bytes(at: 16, count: 4) == Data("MOBI".utf8),
              let compression = record.uint16(at: 0),
              let encryption = record.uint16(at: 12),
              let length = record.uint32(at: 20),
              record.bytes(at: 16, count: Int(length)) != nil else { return nil }

        let encoding: String.Encoding = record.uint32(at: 28) == 65001 ? .utf8 : .windowsCP1252

        var fullName: String?
        if let offset = record.uint32(at: 84), let count = record.uint32(at: 88), count > 0,
           let bytes = record.bytes(at: Int(offset), count: Int(count)) {
            fullName = decode(bytes, encoding)
        }

        let hasEXTHFlag = (record.uint32(at: 128) ?? 0) & 0x40 != 0
        let exth = hasEXTHFlag ? exthRecords(in: record, at: 16 + Int(length)) : nil

        return MOBIHeader(
            compression: compression,
            encryption: encryption,
            encoding: encoding,
            version: record.uint32(at: 36) ?? 0,
            fullName: fullName,
            localeLanguage: record.bytes(at: 95, count: 1)?.first ?? 0,
            firstImageIndex: record.uint32(at: 108) ?? .max,
            hasEXTH: exth != nil,
            exth: exth ?? [:])
    }

    /// Nil without an "EXTH" magic. A malformed entry ends parsing and keeps
    /// what was read; the block's declared length is not trusted.
    private static func exthRecords(in record: Data, at start: Int) -> [UInt32: [Data]]? {
        guard record.bytes(at: start, count: 4) == Data("EXTH".utf8) else { return nil }
        var records: [UInt32: [Data]] = [:]
        guard let count = record.uint32(at: start + 8) else { return records }

        var offset = start + 12
        for _ in 0..<count {
            guard let type = record.uint32(at: offset),
                  let length = record.uint32(at: offset + 4), length >= 8,
                  let value = record.bytes(at: offset + 8, count: Int(length) - 8) else { break }
            records[type, default: []].append(value)
            offset += Int(length)
        }
        return records
    }

    private static func decode(_ bytes: Data, _ encoding: String.Encoding) -> String? {
        if encoding == .utf8 { return String(decoding: bytes, as: UTF8.self) }
        // A few byte values are undefined in CP-1252; Latin-1 accepts them all.
        return String(data: bytes, encoding: encoding) ?? String(data: bytes, encoding: .isoLatin1)
    }
}

/// All reads of file bytes go through `bytes(at:count:)`. Offsets are relative
/// to the start of the data, whatever its slice indices are.
private extension Data {
    func bytes(at offset: Int, count length: Int) -> Data? {
        guard offset >= 0, length >= 0, offset <= count, length <= count - offset else { return nil }
        let start = startIndex + offset
        return subdata(in: start..<start + length)
    }

    func uint16(at offset: Int) -> UInt16? {
        bytes(at: offset, count: 2)?.reduce(0) { $0 << 8 | UInt16($1) }
    }

    func uint32(at offset: Int) -> UInt32? {
        bytes(at: offset, count: 4)?.reduce(0) { $0 << 8 | UInt32($1) }
    }
}
