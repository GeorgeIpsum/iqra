/// Which shared identifiers make an imported file look like a book already in the library.
/// A match always asks; it never attaches by itself.
public enum DuplicateMatching: String, CaseIterable, Sendable {
    case isbn, isbnOrUUID

    var identifierTypes: Set<String> {
        switch self {
        case .isbn: ["isbn"]
        case .isbnOrUUID: ["isbn", "uuid"]
        }
    }
}
