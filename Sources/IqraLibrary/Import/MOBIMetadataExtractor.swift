import Foundation
import IqraCore

/// Classifies a MOBI / KF8 file and maps its headers to catalogue metadata.
/// The book text is never read.
public enum MOBIMetadataExtractor {
    static let maxCoverBytes = 20 * 1024 * 1024
    /// A crafted file can repeat one EXTH record tens of thousands of times.
    static let maxValuesPerEXTHType = 64

    public static func extract(fileURL: URL) -> ExtractionResult {
        guard let file = try? MOBIFile.open(fileURL) else { return .rejected(.corruptContainer) }

        let headers = [file.primary] + (file.kf8.map { [$0] } ?? [])
        if headers.contains(where: { $0.encryption != 0 }) { return .rejected(.drmProtected) }
        if !headers.allSatisfy({ supportedCompressions.contains($0.compression) }) {
            return .rejected(.unsupportedFormat)
        }
        // A combined file describes itself in its KF8 half, as foliate reads it.
        let header = file.kf8 ?? file.primary
        if header.version >= 8, !header.hasEXTH { return .rejected(.unsupportedFormat) }

        let title = strings(503, in: header).first
            ?? header.fullName.flatMap(cleaned)
            ?? cleaned(file.palmName)
            ?? fileURL.deletingPathExtension().lastPathComponent
        let language = strings(524, in: header).first ?? localeLanguages[header.localeLanguage]
        let metadata = ExtractedMetadata(
            title: title,
            titleSort: makeTitleSort(title, language: language),
            language: language,
            publisher: strings(101, in: header).first,
            bookDescription: strings(103, in: header).first,
            contributors: strings(100, in: header).map {
                Contributor(name: $0, sortName: authorSort($0), role: .author)
            },
            identifiers: identifiers(in: header))
        return .extracted(metadata, coverData: cover(in: file, header: header, maxBytes: maxCoverBytes))
    }

    /// None, PalmDOC and HUFF/CDIC.
    private static let supportedCompressions: Set<UInt16> = [1, 2, 17480]

    /// MOBI header locale codes (Windows primary language IDs).
    private static let localeLanguages: [UInt8: String] = [
        1: "ar", 4: "zh", 7: "de", 9: "en", 10: "es", 12: "fr",
        16: "it", 17: "ja", 19: "nl", 22: "pt", 25: "ru",
    ]

    // MARK: - Text

    /// Kindle files often store "Last, First", which already is a sort key.
    private static func authorSort(_ name: String) -> String {
        name.contains(",") ? name : EPUBMetadataExtractor.makeAuthorSort(name)
    }

    /// The non-blank values among the first `maxValuesPerEXTHType` records of one type, in file order.
    private static func strings(_ type: UInt32, in header: MOBIHeader) -> [String] {
        (header.exth[type] ?? []).prefix(maxValuesPerEXTHType).compactMap { bytes in
            if header.encoding == .utf8 { return cleaned(String(decoding: bytes, as: UTF8.self)) }
            // A few byte values are undefined in CP-1252; Latin-1 accepts them all.
            return (String(data: bytes, encoding: header.encoding)
                ?? String(data: bytes, encoding: .isoLatin1)).flatMap(cleaned)
        }
    }

    /// Entity-decoded and trimmed; nil when nothing is left.
    private static func cleaned(_ raw: String) -> String? {
        let text = decodingEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static let namedEntities: [Substring: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
    ]

    /// A single pass, so `&amp;lt;` becomes `&lt;`. Unknown or invalid references stay as written.
    private static func decodingEntities(_ text: String) -> String {
        text.replacing(#/&(#[0-9]{1,8}|#[xX][0-9a-fA-F]{1,8}|[a-z]+);/#) { match -> String in
            let name = match.output.1
            guard name.first == "#" else { return namedEntities[name] ?? String(match.output.0) }
            let digits = name.dropFirst()
            let code = digits.first == "x" || digits.first == "X"
                ? UInt32(digits.dropFirst(), radix: 16)
                : UInt32(digits)
            guard let scalar = code.flatMap(Unicode.Scalar.init) else { return String(match.output.0) }
            return String(scalar)
        }
    }

    // MARK: - Identifiers

    private static let maxISBNTextBytes = 64

    /// Only ISBNs and UUIDs; anything else (a bare ASIN, free text) is dropped.
    private static func identifiers(in header: MOBIHeader) -> [BookIdentifier] {
        var found: [BookIdentifier] = []
        func add(_ type: String, _ value: String?) {
            guard let value else { return }
            let identifier = BookIdentifier(type: type, value: value)
            if !found.contains(identifier) { found.append(identifier) }
        }
        for value in strings(104, in: header) {
            add("isbn", normalisedISBN(value))
        }
        for value in strings(112, in: header) {
            add("isbn", dropping("urn:isbn:", from: value).flatMap(normalisedISBN))
        }
        for value in strings(112, in: header) + strings(113, in: header) {
            let bare = dropping("urn:uuid:", from: value) ?? dropping("calibre:", from: value) ?? value
            add("uuid", UUID(uuidString: bare) == nil ? nil : bare.lowercased())
        }
        return found
    }

    /// The rest of `value` after `prefix` (ignoring case); nil without that prefix.
    private static func dropping(_ prefix: String, from value: String) -> String? {
        value.lowercased().hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : nil
    }

    /// The ISBN-10 or ISBN-13 without spaces and hyphens; nil when the checksum fails.
    private static func normalisedISBN(_ value: String) -> String? {
        // Far more than a spaced-out ISBN needs; EXTH values can be nearly the whole file.
        guard value.utf8.count <= maxISBNTextBytes else { return nil }
        let isbn = value.filter { $0 != " " && $0 != "-" }.uppercased()
        let length = isbn.count
        guard length == 10 || length == 13 else { return nil }
        var digits: [Int] = []
        for (index, character) in isbn.enumerated() {
            if length == 10, index == 9, character == "X" {
                digits.append(10)
            } else if character.isASCII, let digit = character.wholeNumberValue {
                digits.append(digit)
            } else {
                return nil
            }
        }
        let weighted = digits.enumerated()
        if length == 10 {
            return weighted.reduce(0) { $0 + (10 - $1.offset) * $1.element } % 11 == 0 ? isbn : nil
        }
        return weighted.reduce(0) { $0 + ($1.offset % 2 == 0 ? 1 : 3) * $1.element } % 10 == 0 ? isbn : nil
    }

    // MARK: - Cover

    private static let imageSignatures = [
        Data([0xFF, 0xD8, 0xFF]), Data([0x89, 0x50, 0x4E, 0x47]), Data("GIF8".utf8),
    ]
    private static let maxScannedRecords = 64

    /// `header` supplies the EXTH offsets. Image records are numbered from the
    /// first header's first-image index, even in a combined file.
    static func cover(in file: MOBIFile, header: MOBIHeader, maxBytes: Int) -> Data? {
        guard file.primary.firstImageIndex != .max else { return nil }
        let firstImage = Int(file.primary.firstImageIndex)

        func image(at index: Int) -> Data? {
            guard let record = file.record(index), record.count <= maxBytes,
                  imageSignatures.contains(where: { record.starts(with: $0) }) else { return nil }
            return record
        }

        // EXTH 201 is the cover, 202 the thumbnail.
        for type: UInt32 in [201, 202] {
            guard let value = header.exth[type]?.first, value.count == 4 else { continue }
            let offset = value.reduce(0) { $0 << 8 | UInt32($1) }
            if offset != .max, let found = image(at: firstImage + Int(offset)) { return found }
        }

        let end = min(file.recordCount, firstImage + maxScannedRecords)
        for index in stride(from: firstImage, to: end, by: 1) {
            if let found = image(at: index) { return found }
        }
        return nil
    }
}
