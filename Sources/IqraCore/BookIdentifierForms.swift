import Foundation

/// The one written form per identifier, so two files of the same book compare equal
/// however each of them writes it.
public extension BookIdentifier {
    /// Sorts a raw identifier into `isbn` (13 digits), `uuid` (lower case, bare) or
    /// `other` (text as written, never used for matching).
    ///
    /// `scheme` is the file's own label, e.g. OPF `opf:scheme`. An unlabelled ISBN-10 is not
    /// recognised: about one random 10-digit number in eleven has a valid check digit.
    static func classify(_ raw: String, scheme: String? = nil) -> BookIdentifier {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let isbnText = dropping("urn:isbn:", from: text) ?? dropping("isbn:", from: text)
        let labelled = isbnText != nil || (scheme?.lowercased().hasPrefix("isbn") ?? false)
        if let isbn = isbn13(from: isbnText ?? text, labelled: labelled) {
            return BookIdentifier(type: "isbn", value: isbn)
        }
        let bare = dropping("urn:uuid:", from: text) ?? dropping("calibre:", from: text) ?? text
        if UUID(uuidString: bare) != nil {
            return BookIdentifier(type: "uuid", value: bare.lowercased())
        }
        return BookIdentifier(type: "other", value: raw)
    }

    /// Re-sorts an identifier stored in an older form. Before M6 the EPUB importer filed
    /// everything without an ISBN label as `uuid`.
    func normalised() -> BookIdentifier {
        switch type {
        case "isbn": return .classify(value, scheme: "isbn")
        case "uuid": return .classify(value)
        default: return self
        }
    }

    /// The rest of `value` after `prefix` (ignoring case); nil without that prefix.
    private static func dropping(_ prefix: String, from value: String) -> String? {
        value.lowercased().hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : nil
    }

    /// Far more than a spaced-out ISBN needs; a crafted file's value can be nearly the whole file.
    private static let maxISBNTextBytes = 64
    private static let separators: Set<Character> =
        ["-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}"]

    private static func isbn13(from text: String, labelled: Bool) -> String? {
        guard text.utf8.count <= maxISBNTextBytes else { return nil }
        let characters = text.filter { !$0.isWhitespace && !separators.contains($0) }.uppercased()
        var digits: [Int] = []
        for (index, character) in characters.enumerated() {
            if characters.count == 10, index == 9, character == "X" {
                digits.append(10)
            } else if character.isASCII, let digit = character.wholeNumberValue {
                digits.append(digit)
            } else {
                return nil
            }
        }
        switch digits.count {
        case 13:
            guard characters.hasPrefix("978") || characters.hasPrefix("979"),
                  checkDigit13(digits.prefix(12)) == digits[12] else { return nil }
            return characters
        case 10 where labelled:
            let sum = digits.enumerated().reduce(0) { $0 + (10 - $1.offset) * $1.element }
            guard sum % 11 == 0 else { return nil }
            let body = [9, 7, 8] + digits.prefix(9)
            return (body + [checkDigit13(body[...])]).map(String.init).joined()
        default:
            return nil
        }
    }

    private static func checkDigit13(_ digits: ArraySlice<Int>) -> Int {
        let sum = digits.enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? 1 : 3) * $1.element }
        return (10 - sum % 10) % 10
    }
}
