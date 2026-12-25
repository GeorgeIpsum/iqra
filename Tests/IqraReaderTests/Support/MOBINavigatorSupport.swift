// Shared by the MOBI reader test classes.
import XCTest
@testable import IqraReader

@MainActor
final class MOBIRecorder: NavigatorDelegate {
    var loaded: (title: String?, toc: [TOCItem])?
    var locators: [Locator] = []
    var errors: [String] = []
    var selections: [SelectionInfo] = []
    var tapped: [UUID] = []
    var hits: [SearchHit] = []
    var searchFinished = false
    var onLoad: (() -> Void)?
    func navigatorDidLoad(title: String?, toc: [TOCItem]) { loaded = (title, toc); onLoad?() }
    func navigator(didRelocate locator: Locator) { locators.append(locator) }
    func navigator(didFail message: String) { errors.append(message) }
    func navigator(didChangeSelection selection: SelectionInfo?) {
        if let selection { selections.append(selection) }
    }
    func navigator(didTapAnnotation id: UUID) { tapped.append(id) }
    func navigator(didFindSearchHit hit: SearchHit) { hits.append(hit) }
    func navigatorDidFinishSearch() { searchFinished = true }
}

struct ReaderTestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

extension XCTestCase {
    @MainActor
    func makeNavigator(_ file: URL, _ recorder: MOBIRecorder,
                       at locator: Locator? = nil) -> EPUBNavigator {
        let nav = EPUBNavigator(bookID: UUID(), bookFileURL: file, initialLocator: locator,
                                settings: .default, format: .mobi)
        nav.webView.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        nav.delegate = recorder
        return nav
    }

    /// Polls for up to 30 s, and gives up at once when the reader reports an error.
    @MainActor
    func waitUntil(_ what: String, _ recorder: MOBIRecorder,
                   _ condition: () async throws -> Bool) async throws {
        let deadline = Date().addingTimeInterval(30)
        while try await !condition() {
            if !recorder.errors.isEmpty {
                throw ReaderTestFailure(message: "reader error waiting for \(what): \(recorder.errors)")
            }
            if Date() > deadline { throw ReaderTestFailure(message: "timed out waiting for \(what)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// The last locator once relocates stop arriving. After a jump foliate reports a position,
    /// lays the section out again and reports the final one, which can be a page away.
    @MainActor
    func settledLocator(of recorder: MOBIRecorder) async throws -> Locator {
        var seen = -1
        while seen != recorder.locators.count {
            seen = recorder.locators.count
            try await Task.sleep(nanoseconds: 700_000_000)
        }
        return try XCTUnwrap(recorder.locators.last)
    }
}
