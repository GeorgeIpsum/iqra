// Tests/IqraReaderTests/MOBINavigatorFeatureTests.swift
import XCTest
import Network
import WebKit
import IqraTestSupport
@testable import IqraReader

/// The rest of the reader on MOBI: search, appearance, hostile content and real files.
final class MOBINavigatorFeatureTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: dir)
    }

    @MainActor
    func testSearchFindsHitsAcrossSectionsWithSpineIndices() async throws {
        let recorder = MOBIRecorder()
        let nav = makeNavigator(try MOBIFixture().write(to: dir), recorder)
        nav.start()
        try await waitUntil("first page", recorder) { !recorder.locators.isEmpty }
        XCTAssertEqual(nav.lastLocator?.spineIndex, 0)

        nav.search(query: "needle")
        try await waitUntil("the search", recorder) { recorder.searchFinished }

        XCTAssertGreaterThanOrEqual(recorder.hits.count, 3)
        XCTAssertEqual(Set(recorder.hits.map { $0.locator.spineIndex }), [0, 1])
        XCTAssertTrue(recorder.hits.allSatisfy { $0.excerptMatch.lowercased() == "needle" })

        // The last hit is in the second section, so reaching it has to move there.
        nav.goTo(cfi: try XCTUnwrap(recorder.hits.last).cfi)
        try await waitUntil("the last hit", recorder) { nav.lastLocator?.spineIndex == 1 }
        XCTAssertEqual(recorder.errors, [])
    }

    @MainActor
    func testAppearanceChangeApplies() async throws {
        let recorder = MOBIRecorder()
        let nav = makeNavigator(try MOBIFixture().write(to: dir), recorder)
        nav.start()
        try await waitUntil("first page", recorder) { !recorder.locators.isEmpty }

        let fontSize = """
            getComputedStyle(document.querySelector('foliate-view')
                .renderer.getContents()[0].doc.documentElement).fontSize
            """
        let before = try await nav.webView.evaluateJavaScript(fontSize) as? String
        XCTAssertEqual(before, "16px")

        var larger = ReaderSettings.default
        larger.fontSizePercent = 150
        nav.apply(settings: larger)
        try await waitUntil("the larger font", recorder) {
            try await nav.webView.evaluateJavaScript(fontSize) as? String == "24px"
        }
        XCTAssertEqual(recorder.errors, [])
    }

    /// A book's own text and box colours must not survive a dark theme (dark blue on
    /// near-black is unreadable), but are left alone on a light one.
    @MainActor
    func testDarkThemeOverridesBookColours() async throws {
        var fixture = MOBIFixture()
        fixture.chapters = [.init(title: "One", bodyHTML: """
            <p id="navy" style="color:#000080">navy words</p>
            <div id="box" style="background-color:#ffffff"><font id="font" color="#333333">grey words</font></div>
            <p><a id="link" href="http://example.invalid/">a link</a></p>
            """)]
        let recorder = MOBIRecorder()
        let nav = makeNavigator(try fixture.write(to: dir), recorder)
        nav.start()
        try await waitUntil("first page", recorder) { !recorder.locators.isEmpty }

        func style(_ id: String, _ property: String) async throws -> String? {
            try await nav.webView.evaluateJavaScript("""
                (() => { const doc = document.querySelector('foliate-view').renderer.getContents()[0]?.doc
                         const element = doc?.getElementById('\(id)')   // absent while a section is laid out again
                         return element ? getComputedStyle(element).\(property) : null })()
                """) as? String
        }
        try await waitUntil("the chapter", recorder) { try await style("navy", "color") != nil }
        let navyOnLight = try await style("navy", "color")
        XCTAssertEqual(navyOnLight, "rgb(0, 0, 128)")
        let boxOnLight = try await style("box", "backgroundColor")
        XCTAssertEqual(boxOnLight, "rgb(255, 255, 255)")

        let darkThemes: [(ReaderTheme, String)] = [
            (.dark, "rgb(214, 214, 214)"), (.grey, "rgb(224, 224, 224)"), (.black, "rgb(200, 200, 200)"),
        ]
        for (theme, text) in darkThemes {
            var dark = ReaderSettings.default
            dark.theme = theme
            nav.apply(settings: dark)
            try await waitUntil("the \(theme.background) theme", recorder) {
                try await style("navy", "color") == text
            }
            let font = try await style("font", "color")
            XCTAssertEqual(font, text)
            let box = try await style("box", "backgroundColor")
            XCTAssertEqual(box, "rgba(0, 0, 0, 0)")
            let link = try await style("link", "color")
            XCTAssertNotEqual(link, text, "links stay distinguishable")
        }
        XCTAssertEqual(recorder.errors, [])
    }

    /// Chapter content tries to run a script, forge bridge messages and load remote files.
    /// A local server stands in for the remote host, so that a load that gets out is seen:
    /// a request to `example.invalid` alone would fail with or without any protection.
    @MainActor
    func testHostileMOBICannotEscapeSandbox() async throws {
        let server = try await LoopbackServer()
        defer { server.stop() }
        let forgedID = UUID()
        let attack = """
            parent.__pwned = true; \
            window.webkit?.messageHandlers?.iqra?.postMessage({type:'relocate',spineIndex:99,totalProgression:0.99,cfi:'epubcfi(/6/999)'}); \
            window.webkit?.messageHandlers?.iqra?.postMessage({type:'annotationTapped',id:'\(forgedID.uuidString)'})
            """
        var fixture = MOBIFixture()
        fixture.chapters = [.init(title: "One", bodyHTML: """
            <p>hostile chapter</p>
            <script>\(attack)</script>
            <img src="x" onerror="\(attack)"/>
            <img src="https://example.invalid/x.png"/>
            <img src="\(server.url)/x.png"/>
            <link rel="stylesheet" href="https://example.invalid/x.css"/>
            <link rel="stylesheet" href="\(server.url)/x.css"/>
            """)]

        let recorder = MOBIRecorder()
        let nav = makeNavigator(try fixture.write(to: dir), recorder)
        nav.start()
        try await waitUntil("loaded and relocated", recorder) {
            recorder.loaded != nil && !recorder.locators.isEmpty
        }
        // Every hostile element must have reached the page and finished trying, or the
        // assertions below prove nothing. Messages posted before this reply arrive before it.
        try await waitUntil("the hostile content to settle", recorder) {
            try await nav.webView.evaluateJavaScript("""
                (() => {
                const doc = document.querySelector('foliate-view').renderer.getContents()[0].doc
                return doc.readyState === 'complete'
                    && doc.querySelectorAll('script').length === 1
                    && doc.querySelectorAll('link[rel=stylesheet]').length === 2
                    && doc.images.length === 3
                    && [...doc.images].every(image => image.complete)
                })()
                """) as? Bool == true
        }

        let pwned = try await nav.webView.evaluateJavaScript("window.__pwned === true") as? Bool
        XCTAssertEqual(pwned, false, "a chapter script must not run")
        XCTAssertFalse(recorder.locators.contains { $0.spineIndex == 99 })
        XCTAssertFalse(recorder.locators.contains { abs($0.totalProgression - 0.99) < 0.0001 })
        XCTAssertFalse(recorder.locators.contains { $0.cfi == "epubcfi(/6/999)" })
        XCTAssertEqual(recorder.tapped, [], "a forged annotation message must not be accepted")

        XCTAssertEqual(server.connectionCount, 0, "nothing may reach a remote server")
        XCTAssertEqual(recorder.errors, [])
    }

    /// The library decodes the same header titles to these strings
    /// (`MOBIMetadataExtractorTests.testEntitiesDecodedAndCP1252`).
    @MainActor
    func testCP1252EntityTitleMatchesLibraryDecoding() async throws {
        let cases = [("Pride &amp; Prejudice", "Pride & Prejudice"),
                     ("Les Misérables", "Les Misérables")]
        for (stored, shown) in cases {
            var fixture = MOBIFixture()
            fixture.encoding = 1252
            fixture.fullName = stored
            let recorder = MOBIRecorder()
            let nav = makeNavigator(try fixture.write(to: dir), recorder)
            nav.start()
            try await waitUntil("the load", recorder) { recorder.loaded != nil }
            XCTAssertEqual(recorder.loaded?.title, shown)
        }
    }

    @MainActor
    func testEveryRealSampleOpensAndRelocates() async throws {
        try SampleCorpus.skipUnlessPresent()
        let files = SampleCorpus.files(withExtension: "mobi")
            + SampleCorpus.files(withExtension: "azw3")
        XCTAssertGreaterThanOrEqual(files.count, 8)

        // One at a time: each navigator is released before the next file is opened.
        for file in files {
            do {
                try await assertOpensAndTurnsPage(file)
            } catch {
                XCTFail("\(file.lastPathComponent): \(error)")
            }
        }
    }

    // MARK: - Helpers

    @MainActor
    private func assertOpensAndTurnsPage(_ file: URL) async throws {
        let recorder = MOBIRecorder()
        let nav = makeNavigator(file, recorder)
        defer {
            nav.webView.stopLoading()
            nav.delegate = nil
        }
        nav.start()
        try await waitUntil("loaded and relocated", recorder) {
            recorder.loaded != nil && !recorder.locators.isEmpty
        }
        let first = try await settledLocator(of: recorder)

        nav.next()
        try await waitUntil("the next page", recorder) {
            guard let now = nav.lastLocator else { return false }
            return now.cfi != first.cfi && now.totalProgression > first.totalProgression
        }
        XCTAssertEqual(recorder.errors, [], file.lastPathComponent)
    }
}

/// Listens on the loopback interface and counts whoever connects, answering nothing.
private final class LoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var connections = 0

    var url: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }
    var connectionCount: Int { lock.withLock { connections } }

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            if let self { self.lock.withLock { self.connections += 1 } }
            connection.cancel()
        }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    ready.resume()
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    ready.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: .global())
        }
    }

    func stop() { listener.cancel() }
}
