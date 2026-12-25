/// The bookmark that covers what the reader is looking at: one at exactly this place, else one
/// on another visible page. `visiblePages` is empty for formats without numbered pages.
public func bookmark(in annotations: [Annotation], at locator: Locator, visiblePages: [Int]) -> Annotation? {
    let bookmarks = annotations.filter { $0.kind == .bookmark }
    return bookmarks.first { $0.locator.anchorKey == locator.anchorKey }
        ?? bookmarks.first { $0.locator.cfi == nil && visiblePages.contains($0.locator.spineIndex) }
}
