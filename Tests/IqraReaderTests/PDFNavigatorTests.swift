import XCTest
import PDFKit
@testable import IqraReader

final class PDFNavigatorTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func testPageLocatorMath() {
        let mid = PDFNavigator.pageLocator(pageIndex: 5, pageCount: 11, tocLabel: nil)
        XCTAssertEqual(mid.spineIndex, 5)
        XCTAssertNil(mid.cfi)
        XCTAssertEqual(mid.totalProgression, 0.5, accuracy: 0.0001)
        // first page = 0, last = 1
        XCTAssertEqual(PDFNavigator.pageLocator(pageIndex: 0, pageCount: 11, tocLabel: nil).totalProgression, 0)
        XCTAssertEqual(PDFNavigator.pageLocator(pageIndex: 10, pageCount: 11, tocLabel: nil).totalProgression, 1)
        // the only page of a book is also its last
        XCTAssertEqual(PDFNavigator.pageLocator(pageIndex: 0, pageCount: 1, tocLabel: nil).totalProgression, 1)
    }

    func testTOCEmptyForOutlinelessPDF() throws {
        let url = try PDFFixtures.makePDF(pageCount: 3, dir: dir)
        let doc = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(PDFNavigator.toc(from: doc).count, 0)   // generated PDFs have no outline
    }

    @MainActor
    func testLoadsDocumentAndReportsLoadThenRelocate() async throws {
        let url = try PDFFixtures.makePDF(pageCount: 4, texts: ["Alpha", "Beta", "Gamma", "Delta"], dir: dir)
        let nav = try XCTUnwrap(PDFNavigator(bookID: UUID(), bookFileURL: url, initialLocator: nil))
        nav.pdfView.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        let recorder = PDFRecorder()
        nav.delegate = recorder
        let loaded = expectation(description: "loaded")
        recorder.onLoad = { loaded.fulfill() }
        nav.start()
        await fulfillment(of: [loaded], timeout: 10)
        XCTAssertEqual(nav.pageCount, 4)

        // navigate and observe a relocate
        let moved = expectation(description: "moved"); moved.assertForOverFulfill = false
        recorder.onRelocate = { if recorder.locators.last?.spineIndex ?? 0 >= 2 { moved.fulfill() } }
        nav.goTo(locator: PDFNavigator.pageLocator(pageIndex: 2, pageCount: 4, tocLabel: nil))
        await fulfillment(of: [moved], timeout: 10)
        XCTAssertEqual(recorder.locators.last?.spineIndex, 2)
    }

    // MARK: - Two pages

    func testSpreads() {
        XCTAssertEqual(PDFNavigator.spread(containing: 0, pageCount: 6), [0])
        XCTAssertEqual(PDFNavigator.spread(containing: 1, pageCount: 6), [1, 2])
        XCTAssertEqual(PDFNavigator.spread(containing: 2, pageCount: 6), [1, 2])
        XCTAssertEqual(PDFNavigator.spread(containing: 5, pageCount: 6), [5])   // lone last page
        XCTAssertEqual(PDFNavigator.spread(containing: 0, pageCount: 1), [0])
        XCTAssertEqual(PDFNavigator.spread(containing: 1, pageCount: 2), [1])
    }

    private static let wide = CGSize(width: 900, height: 600), tall = CGSize(width: 600, height: 900)

    /// A started navigator in a wide window, once it has reported its first position.
    @MainActor
    private func open(pages: Int, at page: Int = 0, twoPage: Bool) async throws -> (PDFNavigator, PDFRecorder) {
        let url = try PDFFixtures.makePDF(pageCount: pages, dir: dir)
        let nav = try XCTUnwrap(PDFNavigator(
            bookID: UUID(), bookFileURL: url,
            initialLocator: PDFNavigator.pageLocator(pageIndex: page, pageCount: pages, tocLabel: nil),
            settings: ReaderSettings(pdfTwoPage: twoPage)))
        nav.pdfView.frame = CGRect(origin: .zero, size: Self.wide)
        nav.updateLayout(for: Self.wide)
        let recorder = PDFRecorder()
        nav.delegate = recorder
        nav.start()
        try await settle()
        XCTAssertEqual(recorder.locators.last?.spineIndex, page)
        return (nav, recorder)
    }

    /// Lets PDFKit's page notifications, which arrive in later main-actor tasks, be handled.
    private func settle() async throws { try await Task.sleep(for: .milliseconds(200)) }

    @MainActor
    func testTwoPageNeedsAWideArea() async throws {
        let (nav, _) = try await open(pages: 5, twoPage: true)
        XCTAssertEqual(nav.pdfView.displayMode, .twoUp)
        XCTAssertTrue(nav.pdfView.displaysAsBook)
        nav.updateLayout(for: Self.tall)
        XCTAssertEqual(nav.pdfView.displayMode, .singlePage)
        nav.updateLayout(for: Self.wide)
        XCTAssertEqual(nav.pdfView.displayMode, .twoUp)
        nav.apply(settings: ReaderSettings(pdfTwoPage: false))
        XCTAssertEqual(nav.pdfView.displayMode, .singlePage)
    }

    @MainActor
    func testRightHandPageSurvivesSpreadSwitch() async throws {
        let (nav, recorder) = try await open(pages: 5, at: 2, twoPage: false)
        nav.apply(settings: ReaderSettings(pdfTwoPage: true))
        try await settle()
        XCTAssertEqual(nav.visiblePages, [1, 2])
        nav.apply(settings: ReaderSettings(pdfTwoPage: false))
        try await settle()
        XCTAssertEqual(Set(recorder.locators.map(\.spineIndex)), [2])
        XCTAssertEqual(nav.visiblePages, [2])
        XCTAssertEqual(nav.pdfView.currentPage?.label, "3")
    }

    @MainActor
    func testReopeningOnARightHandPageOfASpread() async throws {
        let (nav, recorder) = try await open(pages: 5, at: 2, twoPage: true)
        XCTAssertEqual(nav.visiblePages, [1, 2])
        XCTAssertEqual(Set(recorder.locators.map(\.spineIndex)), [2])
    }

    @MainActor
    func testNextMovesByASpread() async throws {
        let (nav, recorder) = try await open(pages: 5, twoPage: true)
        func step(_ move: () -> Void) async throws -> Int? {
            move()
            try await settle()
            return recorder.locators.last?.spineIndex
        }
        for expected in [1, 3, 3] {
            let page = try await step(nav.next)
            XCTAssertEqual(page, expected)
        }
        XCTAssertEqual(nav.visiblePages, [3, 4])
        XCTAssertEqual(recorder.locators.last?.totalProgression, 1, "a book ending on a spread is finished")
        for expected in [1, 0, 0] {
            let page = try await step(nav.prev)
            XCTAssertEqual(page, expected)
        }
    }

    /// A jump inside the visible spread turns no page, so PDFKit reports nothing.
    @MainActor
    func testJumpWithinASpreadIsReported() async throws {
        let (nav, recorder) = try await open(pages: 5, at: 1, twoPage: true)
        nav.goTo(locator: PDFNavigator.pageLocator(pageIndex: 2, pageCount: 5, tocLabel: nil))
        try await settle()
        XCTAssertEqual(recorder.locators.last?.spineIndex, 2)
    }

    @MainActor
    func testThemeAppliesOnOpen() throws {
        let url = try PDFFixtures.makePDF(pageCount: 1, dir: dir)
        let nav = try XCTUnwrap(PDFNavigator(bookID: UUID(), bookFileURL: url, initialLocator: nil,
                                             settings: ReaderSettings(theme: .sepia)))
        XCTAssertEqual(nav.pdfView.backgroundColor, PlatformColor(hex: "#f4ecd8"))
    }
}

@MainActor
final class PDFRecorder: NavigatorDelegate {
    var loaded: (title: String?, toc: [TOCItem])?
    var locators: [Locator] = []
    var onLoad: (() -> Void)?
    var onRelocate: (() -> Void)?
    func navigatorDidLoad(title: String?, toc: [TOCItem]) { loaded = (title, toc); onLoad?() }
    func navigator(didRelocate locator: Locator) { locators.append(locator); onRelocate?() }
    func navigator(didFail message: String) { XCTFail("PDF error: \(message)") }
}
