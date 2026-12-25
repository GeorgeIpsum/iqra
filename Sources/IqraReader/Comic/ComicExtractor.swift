import Foundation
import ZIPFoundation

/// Extracts a CBZ (zip of images) once into an evictable on-disk cache with a manifest of
/// naturally-sorted, zero-padded pages (spec: comic extraction is cached, not held in the
/// managed library — pages are lazily paged in at read time, not decoded from the zip repeatedly).
public enum ComicExtractor {
    private static let imageExts: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "bmp", "tiff", "heic", "avif"]

    /// True for real page images: excludes macOS zip cruft (`__MACOSX/`), dotfiles (incl.
    /// AppleDouble `._foo` sidecars), `ComicInfo.xml`, and any non-image extension.
    static func isImage(_ path: String) -> Bool {
        let base = (path as NSString).lastPathComponent
        guard !base.hasPrefix("."), !path.hasPrefix("__MACOSX/") else { return false }
        return imageExts.contains((path as NSString).pathExtension.lowercased())
    }

    /// Extract a CBZ's images (natural-sorted) into `cacheDir` as 0000.<ext>… + manifest.json.
    /// Returns the manifest. Idempotent-ish: always re-extracts into a freshly-cleared
    /// `cacheDir`, so a partial/stale extraction never masquerades as complete.
    @discardableResult
    public static func extractCBZ(cbzURL: URL, into cacheDir: URL) throws -> ComicManifest {
        let fm = FileManager.default
        try? fm.removeItem(at: cacheDir)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let archive = try Archive(url: cbzURL, accessMode: .read, pathEncoding: nil)
        let imageEntries = archive.filter { $0.type == .file && isImage($0.path) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        var pages: [ComicManifest.Page] = []
        for (i, entry) in imageEntries.enumerated() {
            let ext = (entry.path as NSString).pathExtension.lowercased()
            let fileName = String(format: "%04d.%@", i, ext)
            let dest = cacheDir.appendingPathComponent(fileName)
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            try data.write(to: dest)
            pages.append(.init(index: i, fileName: fileName))
        }
        var direction = "ltr"
        if let info = archive.first(where: { isComicInfo($0.path) && $0.type == .file }) {
            var xml = Data()
            _ = try? archive.extract(info) { xml.append($0) }
            direction = readingDirection(comicInfoXML: xml)
        }
        let manifest = ComicManifest(pageCount: pages.count, pages: pages, readingDirection: direction)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: cacheDir.appendingPathComponent("manifest.json"), options: .atomic)
        return manifest
    }

    /// Loads a previously-written manifest from `cacheDir`, or nil if the cache can't be
    /// trusted as complete — callers re-extract in that case. Nil when the manifest is absent
    /// or unreadable, was written by an older schema version, disagrees with itself about the
    /// page count, or names any page file that is no longer on disk (the OS may evict
    /// individual cache files without touching manifest.json).
    public static func loadManifest(from cacheDir: URL) -> ComicManifest? {
        guard let data = try? Data(contentsOf: cacheDir.appendingPathComponent("manifest.json")),
              let manifest = try? JSONDecoder().decode(ComicManifest.self, from: data),
              manifest.schemaVersion == ComicManifest.currentSchemaVersion,
              manifest.pages.count == manifest.pageCount else { return nil }
        let fm = FileManager.default
        for page in manifest.pages
        where !fm.fileExists(atPath: cacheDir.appendingPathComponent(page.fileName).path) {
            return nil
        }
        return manifest
    }

    /// True for a `ComicInfo.xml` entry at any depth (case-insensitive), excluding macOS zip cruft.
    static func isComicInfo(_ path: String) -> Bool {
        !path.hasPrefix("__MACOSX/")
            && (path as NSString).lastPathComponent.caseInsensitiveCompare("ComicInfo.xml") == .orderedSame
    }

    /// Reading direction from ComicRack metadata: only `<Manga>YesAndRightToLeft</Manga>` means
    /// right-to-left. Anything else — `Yes`, `No`, `Unknown`, no element, malformed XML — is "ltr".
    /// (IqraReader can't import IqraLibrary's ComicInfo parser, so this is a deliberate small twin.)
    static func readingDirection(comicInfoXML data: Data) -> String {
        let delegate = MangaFieldParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()   // a parse failure still leaves whatever <Manga> closed before the error
        let value = delegate.manga?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.caseInsensitiveCompare("YesAndRightToLeft") == .orderedSame ? "rtl" : "ltr"
    }
}

private final class MangaFieldParser: NSObject, XMLParserDelegate {
    var manga: String?
    private var buffer: String?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "Manga" { buffer = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { buffer? += string }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName: String?) {
        if name == "Manga", let b = buffer { manga = b; buffer = nil }
    }
}
