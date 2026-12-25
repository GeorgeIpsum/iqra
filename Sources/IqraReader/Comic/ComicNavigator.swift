import Foundation
import Observation

@Observable @MainActor public final class ComicNavigator: Navigator {
    public struct PageRef: Identifiable, Equatable, Sendable {
        public let index: Int; public let url: URL; public var id: Int { index }
    }
    @ObservationIgnored public weak var delegate: NavigatorDelegate?
    public private(set) var pages: [PageRef] = []
    public private(set) var readingDirection: String = "ltr"
    public var currentIndex: Int = 0 {
        didSet { if currentIndex != oldValue { emitRelocate() } }
    }

    private let comicFileURL: URL
    private let cacheDir: URL
    private let initialLocator: Locator?

    public init(bookID: UUID, comicFileURL: URL, cacheDir: URL, initialLocator: Locator?) {
        self.comicFileURL = comicFileURL; self.cacheDir = cacheDir; self.initialLocator = initialLocator
    }

    public func start() {
        Task { [weak self] in await self?.loadAndStart() }
    }

    private func loadAndStart() async {
        let cbz = comicFileURL
        let dir = cacheDir
        let manifest: ComicManifest
        do {
            manifest = try await Task.detached {
                if let loaded = ComicExtractor.loadManifest(from: dir) { return loaded }
                return try ComicExtractor.extractCBZ(cbzURL: cbz, into: dir)
            }.value
        } catch {
            delegate?.navigator(didFail: "Couldn't open comic: \(error)")
            return
        }
        guard !manifest.pages.isEmpty else {
            delegate?.navigator(didFail: "This comic has no pages.")
            return
        }
        readingDirection = manifest.readingDirection
        pages = manifest.pages.map { PageRef(index: $0.index, url: dir.appendingPathComponent($0.fileName)) }
        // No title: the navigator is handed the managed copy ("<formatID>.cbz"), whose file name
        // is a UUID, not a title. The app supplies the catalogue title.
        delegate?.navigatorDidLoad(title: nil, toc: [])
        let restore = min(max(0, initialLocator?.spineIndex ?? 0), max(0, pages.count - 1))
        currentIndex = restore
        if restore == 0 { emitRelocate() }   // didSet already emitted for a non-zero restore; only page 0 (0→0) needs the explicit call
    }

    public func goTo(locator: Locator) {
        currentIndex = min(max(0, locator.spineIndex), max(0, pages.count - 1))
    }
    public func next() { if currentIndex < pages.count - 1 { currentIndex += 1 } }
    public func prev() { if currentIndex > 0 { currentIndex -= 1 } }

    private func emitRelocate() {
        guard !pages.isEmpty else { return }
        // The only page of a one-page comic is also its last.
        let progression = pages.count > 1 ? Double(currentIndex) / Double(pages.count - 1) : 1
        delegate?.navigator(didRelocate: Locator(spineIndex: currentIndex, cfi: nil,
                                                 totalProgression: progression))
    }
}
