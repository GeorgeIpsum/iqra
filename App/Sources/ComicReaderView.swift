// App/Sources/ComicReaderView.swift
import SwiftUI
import ImageIO
import IqraReader

struct ComicReaderView: View {
    @Bindable var navigator: ComicNavigator

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(navigator.pages) { page in
                    ComicPageCell(url: page.url)
                        .containerRelativeFrame(.horizontal)
                        .id(page.index)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: Binding(
            get: { navigator.currentIndex },
            set: { if let i = $0 { navigator.currentIndex = i } }))
        .environment(\.layoutDirection, navigator.readingDirection == "rtl" ? .rightToLeft : .leftToRight)
        .background(.black)
        .ignoresSafeArea()
    }
}

/// Decodes its page lazily (downsampled, off-main) and releases on disappear — so only the
/// visible ±1 pages are ever held decoded, regardless of comic length.
private struct ComicPageCell: View {
    /// `.failed` is distinct from `.loading` so a corrupt or missing page says so instead of
    /// sitting on the same black as a page that is still decoding.
    private enum Phase { case loading, loaded(CGImage), failed }

    let url: URL
    @State private var phase: Phase = .loading
    var body: some View {
        Group {
            switch phase {
            case .loading:
                Color.black
            case let .loaded(cg):
                Image(decorative: cg, scale: 1, orientation: .up).resizable().scaledToFit()
            case .failed:
                ZStack {
                    Color.black
                    // Explicit light-on-black: the page backdrop is always black, so a
                    // system-appearance style (.secondary) would vanish in light mode.
                    Label("Couldn't load this page", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .task(id: url) {
            let decoded = await Task.detached { Self.downsample(url, maxPixel: 2048) }.value
            guard !Task.isCancelled else { return }
            phase = decoded.map(Phase.loaded) ?? .failed
        }
        .onDisappear { phase = .loading }
    }
    nonisolated static func downsample(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}
