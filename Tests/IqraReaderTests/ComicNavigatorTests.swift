// Tests/IqraReaderTests/ComicNavigatorTests.swift
import XCTest
import ZIPFoundation
@testable import IqraReader

final class ComicNavigatorTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    func makeCBZ(pages: Int) throws -> URL {
        let url = dir.appendingPathComponent(UUID().uuidString + ".cbz")
        let a = try Archive(url: url, accessMode: .create, pathEncoding: nil)
        for i in 0..<pages {
            let bytes = Data([0xFF, 0xD8, UInt8(i)])
            try a.addEntry(with: String(format: "%03d.jpg", i), type: .file,
                           uncompressedSize: Int64(bytes.count),
                           provider: { p, s in bytes.subdata(in: Int(p)..<Int(p)+s) })
        }
        return url
    }

    @MainActor
    func testStartExtractsLoadsAndRestores() async throws {
        let cbz = try makeCBZ(pages: 5)
        let cache = dir.appendingPathComponent("cache")
        let nav = ComicNavigator(bookID: UUID(), comicFileURL: cbz, cacheDir: cache,
                                 initialLocator: Locator(spineIndex: 3, cfi: nil, totalProgression: 0.75))
        let rec = ComicRecorder(); nav.delegate = rec
        let loaded = expectation(description: "loaded"); rec.onLoad = { loaded.fulfill() }
        nav.start()
        await fulfillment(of: [loaded], timeout: 10)
        XCTAssertEqual(nav.pages.count, 5)
        XCTAssertEqual(nav.currentIndex, 3)                        // restored
        XCTAssertTrue(FileManager.default.fileExists(atPath: nav.pages[0].url.path))
    }

    @MainActor
    func testStartEmitsExactlyOneRelocate() async throws {
        // Test non-zero restore: restore = 3 should emit exactly one relocate
        let cbz = try makeCBZ(pages: 5)
        let cache1 = dir.appendingPathComponent("cache1")
        let nav1 = ComicNavigator(bookID: UUID(), comicFileURL: cbz, cacheDir: cache1,
                                  initialLocator: Locator(spineIndex: 3, cfi: nil, totalProgression: 0.75))
        let rec1 = ComicRecorder(); nav1.delegate = rec1
        let loaded1 = expectation(description: "loaded1"); rec1.onLoad = { loaded1.fulfill() }
        nav1.start()
        await fulfillment(of: [loaded1], timeout: 10)
        XCTAssertEqual(rec1.locators.count, 1, "Non-zero restore (3) should emit exactly one relocate")
        XCTAssertEqual(rec1.locators.first?.spineIndex, 3)

        // Test zero restore: restore = 0 should emit exactly one relocate
        let cache2 = dir.appendingPathComponent("cache2")
        let nav2 = ComicNavigator(bookID: UUID(), comicFileURL: cbz, cacheDir: cache2,
                                  initialLocator: nil)  // nil → restore = 0
        let rec2 = ComicRecorder(); nav2.delegate = rec2
        let loaded2 = expectation(description: "loaded2"); rec2.onLoad = { loaded2.fulfill() }
        nav2.start()
        await fulfillment(of: [loaded2], timeout: 10)
        XCTAssertEqual(rec2.locators.count, 1, "Zero restore should emit exactly one relocate")
        XCTAssertEqual(rec2.locators.first?.spineIndex, 0)
    }

    @MainActor
    func testOnlyPageIsAlsoTheLast() async throws {
        let nav = ComicNavigator(bookID: UUID(), comicFileURL: try makeCBZ(pages: 1),
                                 cacheDir: dir.appendingPathComponent("cache"), initialLocator: nil)
        let rec = ComicRecorder(); nav.delegate = rec
        let loaded = expectation(description: "loaded"); rec.onLoad = { loaded.fulfill() }
        nav.start()
        await fulfillment(of: [loaded], timeout: 10)
        XCTAssertEqual(rec.locators.last?.totalProgression, 1)
    }

    /// Otherwise the reader would wait forever for a first page.
    @MainActor
    func testComicWithoutPagesFails() async throws {
        let url = dir.appendingPathComponent("empty.cbz")
        let archive = try Archive(url: url, accessMode: .create, pathEncoding: nil)
        try archive.addEntry(with: "readme.txt", type: .file, uncompressedSize: Int64(2),
                             provider: { _, _ in Data("hi".utf8) })
        let nav = ComicNavigator(bookID: UUID(), comicFileURL: url,
                                 cacheDir: dir.appendingPathComponent("cache"), initialLocator: nil)
        let recorder = FailureRecorder()
        nav.delegate = recorder
        let failed = expectation(description: "failed")
        recorder.onFail = { failed.fulfill() }
        nav.start()
        await fulfillment(of: [failed], timeout: 10)
        XCTAssertEqual(recorder.errors, ["This comic has no pages."])
        XCTAssertEqual(recorder.relocates, 0)
    }

    @MainActor
    func testPageChangeEmitsRelocate() async throws {
        let cbz = try makeCBZ(pages: 4)
        let nav = ComicNavigator(bookID: UUID(), comicFileURL: cbz,
                                 cacheDir: dir.appendingPathComponent("c"), initialLocator: nil)
        let rec = ComicRecorder(); nav.delegate = rec
        let loaded = expectation(description: "loaded"); rec.onLoad = { loaded.fulfill() }
        nav.start(); await fulfillment(of: [loaded], timeout: 10)

        nav.goTo(locator: Locator(spineIndex: 2, cfi: nil, totalProgression: 0))
        XCTAssertEqual(nav.currentIndex, 2)
        XCTAssertEqual(rec.locators.last?.spineIndex, 2)
        XCTAssertEqual(rec.locators.last?.totalProgression ?? 0, 2.0/3.0, accuracy: 0.001)
    }

    @MainActor
    func testReextractsWhenAPageFileWasEvicted() async throws {
        let cbz = try makeCBZ(pages: 5)
        let cache = dir.appendingPathComponent("evicted")
        try ComicExtractor.extractCBZ(cbzURL: cbz, into: cache)
        try FileManager.default.removeItem(at: cache.appendingPathComponent("0002.jpg"))
        let nav = ComicNavigator(bookID: UUID(), comicFileURL: cbz, cacheDir: cache, initialLocator: nil)
        let rec = ComicRecorder(); nav.delegate = rec
        let loaded = expectation(description: "loaded"); rec.onLoad = { loaded.fulfill() }
        nav.start(); await fulfillment(of: [loaded], timeout: 10)
        XCTAssertEqual(nav.pages.count, 5)
        for p in nav.pages { XCTAssertTrue(FileManager.default.fileExists(atPath: p.url.path), p.url.lastPathComponent) }
    }

    @MainActor
    func testDoesNotReportManagedFileNameAsTitle() async throws {
        // The app hands the navigator the managed copy "<formatID>.cbz"; its file name is not a title.
        let cbz = try makeCBZ(pages: 2)
        let nav = ComicNavigator(bookID: UUID(), comicFileURL: cbz,
                                 cacheDir: dir.appendingPathComponent("t"), initialLocator: nil)
        let rec = ComicRecorder(); nav.delegate = rec
        let loaded = expectation(description: "loaded"); rec.onLoad = { loaded.fulfill() }
        nav.start(); await fulfillment(of: [loaded], timeout: 10)
        XCTAssertEqual(rec.titles, [nil])
    }
}

@MainActor
final class ComicRecorder: NavigatorDelegate {
    var locators: [Locator] = []
    var onLoad: (() -> Void)?
    var titles: [String?] = []
    func navigatorDidLoad(title: String?, toc: [TOCItem]) { titles.append(title); onLoad?() }
    func navigator(didRelocate locator: Locator) { locators.append(locator) }
    func navigator(didFail message: String) { XCTFail(message) }
}

@MainActor
private final class FailureRecorder: NavigatorDelegate {
    var errors: [String] = []
    var relocates = 0
    var onFail: (() -> Void)?
    func navigatorDidLoad(title: String?, toc: [TOCItem]) {}
    func navigator(didRelocate locator: Locator) { relocates += 1 }
    func navigator(didFail message: String) { errors.append(message); onFail?() }
}
