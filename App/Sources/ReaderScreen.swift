// App/Sources/ReaderScreen.swift
import SwiftUI
import WebKit
import IqraReader
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Reads the size of the view it's attached to via `.background`, without altering layout.
private struct SizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

struct ReaderScreen: View {
    @State var model: ReaderViewModel
    let settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var showAppearance = false
    @State private var showTOC = false
    @State private var showAnnotations = false
    @State private var showSearch = false
    @State private var showJumpSpinner = false
    // Defaults to "infinite" so, before the first layout pass reports a real size, the
    // clamp math below is a no-op and behaves exactly like the old top/left-only clamp.
    @State private var containerSize = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)

    var body: some View {
        readerSurface
            .overlay { loadingOverlay }
            .task(id: model.isJumping) {
                // Most jumps land at once; a spinner that only flashes is worse than none.
                showJumpSpinner = false
                guard model.isJumping, (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                showJumpSpinner = true
            }
            .ignoresSafeArea(edges: .bottom)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: SizePreferenceKey.self, value: proxy.size)
            })
            .onPreferenceChange(SizePreferenceKey.self) { containerSize = $0 }
            .navigationTitle(model.title ?? "")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItemGroup {
                    Text("\(model.progressPercent)%").font(.caption).foregroundStyle(.secondary)
                    Button("Previous", systemImage: "chevron.left") { model.navigator.prev() }
                    Button("Next", systemImage: "chevron.right") { model.navigator.next() }
                    Button("Contents", systemImage: "list.bullet") { showTOC = true }
                        .disabled(model.toc.isEmpty)
                    if model.canSearch {
                        Button("Find", systemImage: "magnifyingglass") { showSearch = true }
                    }
                    if model.canConfigureAppearance {
                        Button("Appearance", systemImage: "textformat.size") { showAppearance = true }
                    }
                    Button(model.isCurrentPositionBookmarked ? "Bookmarked" : "Bookmark",
                           systemImage: model.isCurrentPositionBookmarked ? "bookmark.fill" : "bookmark") {
                        model.toggleBookmarkAtCurrentPosition()
                    }
                    Button("Annotations", systemImage: "list.bullet.rectangle") { showAnnotations = true }
                }
            }
            .popover(isPresented: $showAppearance) {
                Form { ReadingControls(settings: settings, rows: model.navigator is PDFNavigator ? .pdf : .reflowable) }
                    .padding()
                    .frame(minWidth: 280)
            }
            // `initial`: a reader kept from an earlier visit may have missed a change.
            .onChange(of: settings.readerSettings, initial: true) { _, new in model.apply(new) }
            .sheet(isPresented: $showTOC) { TOCList(items: model.toc, model: model) }
            .overlay(alignment: .topLeading) {
                if let sel = model.currentSelection {
                    // The bar's width isn't known before layout; 260pt is a reasonable
                    // estimate for the 5 swatches + divider + copy button (with padding).
                    let barWidth: CGFloat = 260
                    let barHeight: CGFloat = 44
                    let maxX = max(8, containerSize.width - barWidth - 8)
                    let maxY = max(8, containerSize.height - barHeight - 8)
                    // Anchor above the selection when there's room; clamp on every edge so a
                    // selection near the trailing/bottom/top edge still renders on-screen.
                    let x = min(max(8, sel.rect.x), maxX)
                    let y = min(max(8, sel.rect.y - 52), maxY)
                    SelectionColorBar(
                        onPick: { model.createHighlight(color: $0) },
                        onCopy: {
                            #if os(macOS)
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(sel.text, forType: .string)
                            #else
                            UIPasteboard.general.string = sel.text
                            #endif
                            model.clearSelection()
                        },
                        onDismiss: { model.clearSelection() })
                        // The rect is in web-view coordinates (bridge already mapped iframe→host).
                        .offset(x: x, y: y)
                        .transition(.opacity)
                }
            }
            .sheet(item: Binding(get: { model.activeAnnotation },
                                  set: { if $0 == nil { model.dismissActiveAnnotation() } })) { ann in
                NoteEditor(annotation: ann,
                           onSave: { model.setNote($0, for: ann) },
                           onChangeColor: { model.changeColor($0, for: ann) },
                           onDelete: { model.deleteAnnotation(ann) })
            }
            .sheet(isPresented: $showAnnotations) {
                AnnotationsListView(annotations: model.annotations,
                                    onOpen: { model.goTo($0) },
                                    onDelete: { model.deleteAnnotation($0) })
            }
            .sheet(isPresented: $showSearch, onDismiss: { model.clearSearch() }) {
                SearchView(model: model)
            }
            .alert("Reader error", isPresented: .init(get: { model.readerError != nil },
                                                      set: { if !$0 { model.readerError = nil } })) {
                Button("OK") { model.readerError = nil }
            } message: { Text(model.readerError ?? "") }
            #if os(macOS)
            // Arrow keys are spatial: in a right-to-left comic (manga) the next page is to the
            // left. The toolbar's Previous/Next stay semantic.
            .onKeyPress(.leftArrow) {
                if isRTLComic { model.navigator.next() } else { model.navigator.prev() }
                return .handled
            }
            .onKeyPress(.rightArrow) {
                if isRTLComic { model.navigator.prev() } else { model.navigator.next() }
                return .handled
            }
            #endif
    }

    /// Opening covers the page in the theme's own colour, which also hides the white page a web
    /// view shows before the theme applies. A slow jump only adds a spinner.
    @ViewBuilder private var loadingOverlay: some View {
        if model.isOpening || showJumpSpinner {
            let theme = settings.readerSettings.theme
            ZStack {
                if model.isOpening { Color(hex: theme.background) }
                ProgressView()
                    .environment(\.colorScheme, theme.isDark ? .dark : .light)
            }
            .allowsHitTesting(model.isOpening)
        }
    }

    private var isRTLComic: Bool {
        (model.navigator as? ComicNavigator)?.readingDirection == "rtl"
    }

    @ViewBuilder private var readerSurface: some View {
        if let epub = model.navigator as? EPUBNavigator {
            WebViewContainer(webView: epub.webView)
        } else if let pdf = model.navigator as? PDFNavigator {
            PDFReaderView(navigator: pdf)
        } else if let comic = model.navigator as? ComicNavigator {
            ComicReaderView(navigator: comic)
        } else {
            ContentUnavailableView("Unsupported", systemImage: "book.closed")
        }
    }
}

private struct TOCList: View {
    let items: [TOCItem]
    let model: ReaderViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { TOCLevel(items: items, model: model, dismiss: dismiss) }
                .navigationTitle("Contents")
                .toolbar { ToolbarItem { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        // A List in a macOS sheet has no intrinsic size; without this the sheet collapses to
        // its title and Done button and the rows are invisible.
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}

private struct TOCLevel: View {
    let items: [TOCItem]
    let model: ReaderViewModel
    let dismiss: DismissAction

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            Button(item.label) {
                // TOC href format differs per navigator: EPUB hands back a file href/fragment
                // (resolved via the cfi branch of goTo(locator:)), while PDF hands back the
                // destination page index as a string (only spineIndex is honored). goToTOC(_:)
                // tells the two apart with Int(href) and routes to the format-appropriate field.
                model.goToTOC(item)
                dismiss()
            }
            if let sub = item.subitems {
                TOCLevel(items: sub, model: model, dismiss: dismiss).padding(.leading, 16)
            }
        }
    }
}

private struct WebViewContainer {
    let webView: WKWebView
}

#if os(macOS)
extension WebViewContainer: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#else
extension WebViewContainer: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#endif
