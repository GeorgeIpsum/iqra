// Tests/IqraReaderTests/MOBINavigatorTests.swift
import XCTest
import WebKit
import IqraTestSupport
@testable import IqraReader

@MainActor
private final class MOBIRecorder: NavigatorDelegate {
    var loaded: (title: String?, toc: [TOCItem])?
    var locators: [Locator] = []
    var errors: [String] = []
    var selections: [SelectionInfo] = []
    var tapped: [UUID] = []
    var onLoad: (() -> Void)?
    func navigatorDidLoad(title: String?, toc: [TOCItem]) { loaded = (title, toc); onLoad?() }
    func navigator(didRelocate locator: Locator) { locators.append(locator) }
    func navigator(didFail message: String) { errors.append(message) }
    func navigator(didChangeSelection selection: SelectionInfo?) {
        if let selection { selections.append(selection) }
    }
    func navigator(didTapAnnotation id: UUID) { tapped.append(id) }
}

/// A word in the rendered section, addressed by character offset into the body text. That
/// address owes nothing to CFIs, so it can check independently where a highlight landed.
private struct Word: Decodable, Equatable {
    let index: Int
    let start: Int
    let text: String
}

final class MOBINavigatorTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: dir)
    }

    // MARK: - Opening

    @MainActor
    func testOpensSyntheticMOBIReportsTOCAndRelocates() async throws {
        let recorder = MOBIRecorder()
        let nav = makeNavigator(try MOBIFixture().write(to: dir), recorder)
        nav.start()
        try await waitUntil("loaded and relocated", recorder) {
            recorder.loaded != nil && !recorder.locators.isEmpty
        }

        XCTAssertEqual(recorder.loaded?.title, "Fixture Book")
        XCTAssertEqual(recorder.loaded?.toc.map(\.label), ["One", "Two"])
        let locator = try XCTUnwrap(recorder.locators.last)
        XCTAssertTrue(try XCTUnwrap(locator.cfi).hasPrefix("epubcfi("))
        XCTAssertNil(locator.spineHref, "MOBI section ids are integers, not hrefs")
        XCTAssertEqual(recorder.errors, [])
    }

    @MainActor
    func testSingleSectionMOBIWithoutTOCOpens() async throws {
        var fixture = MOBIFixture()
        fixture.chapters = [.init(title: "One", bodyHTML: "<p>first needle here</p>")]
        fixture.includeGuideTOC = false
        let recorder = MOBIRecorder()
        let nav = makeNavigator(try fixture.write(to: dir), recorder)
        nav.start()
        try await waitUntil("loaded and relocated", recorder) {
            recorder.loaded != nil && !recorder.locators.isEmpty
        }

        XCTAssertEqual(recorder.loaded?.toc.isEmpty, true)
        XCTAssertNotNil(recorder.locators.last?.cfi)
        XCTAssertEqual(recorder.errors, [])
    }

    // MARK: - Positions and annotations

    /// Design §4 gate, MOBI 6: sections come from page-break markers.
    @MainActor
    func testAnnotationSurvivesReopen_MOBI6() async throws {
        let file = try MOBIFixture().write(to: dir)
        try await assertAnnotationSurvivesReopen(file) { nav, recorder in
            let two = try XCTUnwrap(recorder.loaded?.toc.first { $0.label == "Two" }?.href)
            nav.goTo(cfi: two)
            try await self.waitUntil("chapter two", recorder) { nav.lastLocator?.spineIndex == 1 }
            // The word occurs twice in this chapter; the second one also proves that the
            // highlight does not simply land on the first match.
            return try await self.word("""
                const { doc, index } = content()
                const start = doc.body.textContent.lastIndexOf('needle')
                return { index, start, text: 'needle' }
                """, in: nav)
        }
    }

    /// Design §4 gate, KF8: sections come from the skeleton and fragment tables.
    @MainActor
    func testAnnotationSurvivesReopen_KF8() async throws {
        try SampleCorpus.skipUnlessPresent()
        let file = try XCTUnwrap(SampleCorpus.files(withExtension: "azw3")
            .first { $0.lastPathComponent == "Sway.azw3" })
        try await assertAnnotationSurvivesReopen(file) { nav, recorder in
            for _ in 0..<20 {
                // Awaits the page turn itself: a late relocate from the page before can arrive
                // while the next section is still loading.
                _ = try await nav.webView.callAsyncJavaScript("await iqra.next()", contentWorld: .page)
                let word = try? await self.word("""
                    const { doc, index } = content()
                    const visible = view.lastLocation.range
                    if (visible.startContainer.ownerDocument !== doc) return null
                    const match = visible.toString().match(/\\p{L}{2,}/u)
                    return match && { index, start: offsetOf(visible) + match.index, text: match[0] }
                    """, in: nav)
                if let word { return word }
            }
            throw Failure(message: "no text in the first 20 pages")
        }
    }

    @MainActor
    func testPositionRestoresAcrossReopen() async throws {
        let body = (0..<120).map { "<p>Paragraph \($0) of steady prose for pagination.</p>" }.joined()
        var fixture = MOBIFixture()
        fixture.chapters = [.init(title: "One", bodyHTML: body), .init(title: "Two", bodyHTML: body)]
        let file = try fixture.write(to: dir)

        let recorder = MOBIRecorder()
        let nav = makeNavigator(file, recorder)
        nav.start()
        try await waitUntil("first page", recorder) { !recorder.locators.isEmpty }
        nav.goTo(fraction: 0.6)
        try await waitUntil("jumped", recorder) { (nav.lastLocator?.totalProgression ?? 0) > 0.5 }
        let saved = try await settledLocator(of: recorder)

        let reopened = MOBIRecorder()
        let nav2 = makeNavigator(file, reopened, at: saved)
        nav2.start()
        try await waitUntil("restored", reopened) { !reopened.locators.isEmpty }
        let restored = try await settledLocator(of: reopened)
        XCTAssertEqual(restored.totalProgression, saved.totalProgression, accuracy: 0.05)
        XCTAssertEqual(restored.cfi, saved.cfi)
        XCTAssertEqual(recorder.errors + reopened.errors, [])
    }

    // MARK: - Files the reader must refuse

    @MainActor
    func testDRMFlaggedMOBIFailsWithErrorNotGarbage() async throws {
        var fixture = MOBIFixture()
        fixture.encryption = 2
        let errors = try await errorsRefusing(fixture.write(to: dir))
        XCTAssertTrue(errors.contains { $0.contains("DRM") }, "\(errors)")
    }

    /// A combined file whose MOBI 6 half is clean but whose KF8 half, the one foliate
    /// opens, is encrypted.
    @MainActor
    func testDRMFlaggedKF8HalfFailsWithError() async throws {
        var kf8 = MOBIFixture()
        kf8.version = 8
        kf8.encryption = 2
        var fixture = MOBIFixture()
        fixture.extraImages = [Self.headerRecord(of: kf8.data())]
        fixture.kf8Boundary = 2 // after the header and the single text record
        let errors = try await errorsRefusing(fixture.write(to: dir))
        XCTAssertTrue(errors.contains { $0.contains("DRM") }, "\(errors)")
    }

    @MainActor
    func testNonMOBIBytesInMOBIFormatFail() async throws {
        let file = dir.appendingPathComponent("zeros.mobi")
        try Data(count: 4096).write(to: file)
        let errors = try await errorsRefusing(file)
        XCTAssertTrue(errors.contains("not a MOBI file"), "\(errors)")
    }

    // MARK: - Helpers

    private struct Failure: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    @MainActor
    private func makeNavigator(_ file: URL, _ recorder: MOBIRecorder,
                               at locator: Locator? = nil) -> EPUBNavigator {
        let nav = EPUBNavigator(bookID: UUID(), bookFileURL: file, initialLocator: locator,
                                settings: .default, format: .mobi)
        nav.webView.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        nav.delegate = recorder
        return nav
    }

    /// Polls for up to 30 s, and gives up at once when the reader reports an error.
    @MainActor
    private func waitUntil(_ what: String, _ recorder: MOBIRecorder,
                           _ condition: () async throws -> Bool) async throws {
        let deadline = Date().addingTimeInterval(30)
        while try await !condition() {
            if !recorder.errors.isEmpty {
                throw Failure(message: "reader error waiting for \(what): \(recorder.errors)")
            }
            if Date() > deadline { throw Failure(message: "timed out waiting for \(what)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// The last locator once relocates stop arriving. After a jump foliate reports a position,
    /// lays the section out again and reports the final one, which can be a page away.
    @MainActor
    private func settledLocator(of recorder: MOBIRecorder) async throws -> Locator {
        var seen = -1
        while seen != recorder.locators.count {
            seen = recorder.locators.count
            try await Task.sleep(nanoseconds: 700_000_000)
        }
        return try XCTUnwrap(recorder.locators.last)
    }

    /// Opens a file that must be refused and returns the errors reported.
    @MainActor
    private func errorsRefusing(_ file: URL) async throws -> [String] {
        let recorder = MOBIRecorder()
        let nav = makeNavigator(file, recorder)
        nav.start()
        let deadline = Date().addingTimeInterval(30)
        while recorder.errors.isEmpty, recorder.loaded == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        // Long enough for a reader that went on regardless to load the book.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertNil(recorder.loaded, "a refused file must never load")
        XCTAssertEqual(recorder.locators, [], "a refused file must never render")
        return recorder.errors
    }

    /// Creates a highlight in one navigator, then opens the file again in a second one and
    /// checks that the same annotation is drawn over, and tappable at, the same text.
    @MainActor
    private func assertAnnotationSurvivesReopen(
        _ file: URL,
        pickWord: (EPUBNavigator, MOBIRecorder) async throws -> Word
    ) async throws {
        let (annotation, word, position) = try await highlight(in: file, pickWord: pickWord)

        let recorder = MOBIRecorder()
        let nav = makeNavigator(file, recorder, at: position)
        recorder.onLoad = { nav.addAnnotation(annotation) } // when the app adds them
        nav.start()
        try await waitUntil("the highlight to be redrawn", recorder) {
            try await self.drawnCount(in: nav) == 1
        }
        recorder.onLoad = nil

        let reopened = try await self.word("""
            const { doc, index } = content()
            const range = rangeAt(\(word.start), \(word.text.utf16.count))
            return { index, start: offsetOf(range), text: range.toString() }
            """, in: nav)
        XCTAssertEqual(reopened, word, "the reopened section must hold the same text")

        // What foliate drew must cover that word and nothing else.
        let misplaced = try await run("""
            const text = rangeAt(\(word.start), \(word.text.utf16.count)).getClientRects()
            const drawn = [...content().overlayer.element.querySelectorAll('rect, path')]
                .map(el => el.getBBox())
            const near = (a, b) => Math.abs(a - b) < 1
            const same = text.length === drawn.length && [...text].every((r, i) =>
                near(r.left, drawn[i].x) && near(r.top, drawn[i].y)
                && near(r.width, drawn[i].width) && near(r.height, drawn[i].height))
            return same ? '' : JSON.stringify({ text: [...text], drawn: drawn.map(b =>
                [b.x, b.y, b.width, b.height]) })
            """, in: nav) as? String
        XCTAssertEqual(misplaced, "", "the highlight must be drawn exactly over the word")

        // A real click on the word goes through foliate's hit test, so it reports the
        // annotation only if the highlight is there.
        try await click(at: word.start, in: nav)
        try await waitUntil("the tap", recorder) { !recorder.tapped.isEmpty }
        XCTAssertEqual(recorder.tapped, [annotation.id])
        XCTAssertEqual(recorder.errors, [])
    }

    /// The first session. Its navigator and web view are released on return.
    @MainActor
    private func highlight(
        in file: URL, pickWord: (EPUBNavigator, MOBIRecorder) async throws -> Word
    ) async throws -> (Annotation, Word, Locator) {
        let recorder = MOBIRecorder()
        let nav = makeNavigator(file, recorder)
        nav.start()
        try await waitUntil("first page", recorder) { !recorder.locators.isEmpty }
        let word = try await pickWord(nav, recorder)

        _ = try await run("""
            const { doc } = content()
            const range = rangeAt(\(word.start), \(word.text.utf16.count))
            const selection = doc.getSelection()
            selection.removeAllRanges()
            selection.addRange(range)
            range.startContainer.parentElement
                .dispatchEvent(new PointerEvent('pointerup', { bubbles: true }))
            return true
            """, in: nav)
        try await waitUntil("the selection", recorder) { !recorder.selections.isEmpty }
        let selection = try XCTUnwrap(recorder.selections.last)
        XCTAssertEqual(selection.text, word.text)
        XCTAssertEqual(selection.spineIndex, word.index)

        let annotation = Annotation(id: UUID(), kind: .highlight, locator: selection.locator,
                                    color: .yellow, note: nil, createdAt: Date(), modifiedAt: Date())
        nav.addAnnotation(annotation)
        try await waitUntil("the highlight to be drawn", recorder) {
            try await self.drawnCount(in: nav) == 1
        }
        nav.webView.stopLoading()
        nav.delegate = nil
        return (annotation, word, try XCTUnwrap(nav.lastLocator))
    }

    /// Runs the body of a function in the reader page.
    @MainActor
    private func run(_ body: String, in nav: EPUBNavigator) async throws -> Any? {
        try await nav.webView.evaluateJavaScript("""
            (() => {
            const view = document.querySelector('foliate-view')
            const content = () => view.renderer.getContents()[0]
            const offsetOf = range => {
                const before = range.cloneRange()
                before.setStart(content().doc.body, 0)
                before.setEnd(range.startContainer, range.startOffset)
                return before.toString().length
            }
            const rangeAt = (start, length) => {
                const { doc } = content()
                const range = doc.createRange()
                const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT)
                const end = start + length
                let position = 0
                for (let node; (node = walker.nextNode());) {
                    const next = position + node.data.length
                    if (position <= start && start < next) range.setStart(node, start - position)
                    if (position < end && end <= next) {
                        range.setEnd(node, end - position)
                        break
                    }
                    position = next
                }
                return range
            }
            \(body)
            })()
            """)
    }

    @MainActor
    private func word(_ body: String, in nav: EPUBNavigator) async throws -> Word {
        guard let object = try await run(body, in: nav) as? [String: Any] else {
            throw Failure(message: "no word found")
        }
        return try JSONDecoder().decode(Word.self, from: JSONSerialization.data(withJSONObject: object))
    }

    /// Highlights drawn in the rendered section; 0 while nothing is rendered yet.
    @MainActor
    private func drawnCount(in nav: EPUBNavigator) async throws -> Int {
        try await run("return view?.renderer?.getContents()[0]?.overlayer?.element.childElementCount ?? 0",
                      in: nav) as? Int ?? 0
    }

    @MainActor
    private func click(at start: Int, in nav: EPUBNavigator) async throws {
        _ = try await run("""
            const { doc } = content()
            const range = rangeAt(\(start), 1)
            const { left, top, width, height } = range.getBoundingClientRect()
            range.startContainer.parentElement.dispatchEvent(new MouseEvent('click', {
                bubbles: true, cancelable: true, view: doc.defaultView,
                clientX: left + width / 2, clientY: top + height / 2 }))
            return true
            """, in: nav)
    }

    private static func headerRecord(of mobi: Data) -> Data {
        func offset(ofRecord index: Int) -> Int {
            mobi[(78 + 8 * index)..<(82 + 8 * index)].reduce(0) { $0 << 8 | Int($1) }
        }
        return mobi.subdata(in: offset(ofRecord: 0)..<offset(ofRecord: 1))
    }
}
