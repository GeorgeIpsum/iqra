import XCTest
@testable import IqraReader

final class BookmarkMatchingTests: XCTestCase {
    private func annotation(_ kind: AnnotationKind, page: Int, cfi: String? = nil) -> Annotation {
        Annotation(id: UUID(), kind: kind, locator: Locator(spineIndex: page, cfi: cfi, totalProgression: 0),
                   color: nil, note: nil, createdAt: Date(), modifiedAt: Date())
    }

    func testEitherPageOfASpreadCounts() {
        let onRight = annotation(.bookmark, page: 2)
        let here = Locator(spineIndex: 1, totalProgression: 0)
        XCTAssertEqual(bookmark(in: [annotation(.highlight, page: 2), onRight], at: here, visiblePages: [1, 2]), onRight)
        XCTAssertNil(bookmark(in: [annotation(.highlight, page: 2)], at: here, visiblePages: [1, 2]))
        XCTAssertNil(bookmark(in: [onRight], at: here, visiblePages: [1]))
    }

    func testTheReadersOwnPageWinsOverItsNeighbour() {
        let left = annotation(.bookmark, page: 1), right = annotation(.bookmark, page: 2)
        XCTAssertEqual(bookmark(in: [left, right], at: Locator(spineIndex: 2, totalProgression: 0),
                                visiblePages: [1, 2]), right)
    }

    func testWithoutPagesOnlyTheExactPlaceCounts() {
        let mark = annotation(.bookmark, page: 0, cfi: "epubcfi(/6/2)")
        XCTAssertEqual(bookmark(in: [mark], at: Locator(spineIndex: 0, cfi: "epubcfi(/6/2)", totalProgression: 0),
                                visiblePages: []), mark)
        XCTAssertNil(bookmark(in: [mark], at: Locator(spineIndex: 0, cfi: "epubcfi(/6/4)", totalProgression: 0),
                              visiblePages: []))
    }
}
