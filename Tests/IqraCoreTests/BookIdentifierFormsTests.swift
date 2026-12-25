import XCTest
@testable import IqraCore

final class BookIdentifierFormsTests: XCTestCase {
    func testISBNForms() {
        let isbn = BookIdentifier(type: "isbn", value: "9780306406157")
        let forms: [(String, String?)] = [
            ("9780306406157", nil), ("978-0-306-40615-7", nil), ("978 0 306 40615 7", "ISBN"),
            ("978\u{2013}0\u{2013}306\u{2013}40615\u{2013}7", nil),       // en dashes
            ("urn:isbn:9780306406157", nil), ("URN:ISBN:0-306-40615-2", nil), ("isbn:0306406152", nil),
            ("0-306-40615-2", "ISBN"), ("0306406152", "isbn-10"), (" 9780306406157\n", nil),
        ]
        for (raw, scheme) in forms {
            XCTAssertEqual(BookIdentifier.classify(raw, scheme: scheme), isbn, raw)
        }
        XCTAssertEqual(BookIdentifier.classify("0 8044 2957 x", scheme: "isbn"),
                       BookIdentifier(type: "isbn", value: "9780804429573"))
    }

    func testNotISBNs() {
        let forms: [(String, String?)] = [
            ("0306406152", nil),                                      // unlabelled ISBN-10
            ("9780306406158", nil), ("978-0-306-40615-8", "ISBN"),    // bad check digit
            ("4006381333931", nil), ("4006381333931", "ISBN"),        // valid EAN-13, not 978/979
            ("com.example.book-1", nil), ("", "isbn"),
            ("978030640615７", nil),                                   // full-width digit
        ]
        for (raw, scheme) in forms {
            XCTAssertEqual(BookIdentifier.classify(raw, scheme: scheme),
                           BookIdentifier(type: "other", value: raw), raw)
        }
    }

    func testUUIDForms() {
        let uuid = BookIdentifier(type: "uuid", value: "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        for raw in ["6F9619FF-8B86-D011-B42D-00C04FC964FF",
                    "urn:uuid:6f9619ff-8b86-d011-b42d-00c04fc964ff",
                    "calibre:6F9619FF-8B86-D011-B42D-00C04FC964FF"] {
            XCTAssertEqual(BookIdentifier.classify(raw), uuid, raw)
        }
    }

    func testNormalisedIsStable() {
        XCTAssertEqual(BookIdentifier(type: "uuid", value: "9781003410126").normalised(),
                       BookIdentifier(type: "isbn", value: "9781003410126"))
        let other = BookIdentifier(type: "other", value: "9780306406157")
        XCTAssertEqual(other.normalised(), other)
        for raw in ["0-306-40615-2", "urn:uuid:6F9619FF-8B86-D011-B42D-00C04FC964FF", "abc"] {
            let once = BookIdentifier.classify(raw, scheme: "isbn")
            XCTAssertEqual(once.normalised(), once, raw)
        }
    }
}
