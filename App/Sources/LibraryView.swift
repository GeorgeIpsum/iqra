import SwiftUI
import UniformTypeIdentifiers
import IqraLibrary

struct LibraryView: View {
    @Bindable var model: LibraryViewModel
    let settings: AppSettings
    @State private var showImporter = false
    @State private var showQuarantine = false
    #if os(iOS)
    @State private var showSettings = false
    #endif

    private let columns = [GridItem(.adaptive(minimum: 140), spacing: 16, alignment: .top)]
    // Allowed import types for the file picker. CBZ has no registered system UTType, so it
    // resolves to a per-extension dynamic type (`dyn.…`); a .cbz file on disk resolves to that
    // SAME dynamic identifier, so including it here enables .cbz selection. `.zip` would NOT
    // work — a .cbz doesn't report conformance to public.zip-archive. CBR stays out (deferred).
    // Kindle files (.mobi, .azw3, .azw, .prc) are listed by extension for the same reason.
    private static let bookTypes: [UTType] = [
        UTType("org.idpf.epub-container") ?? .epub,
        .pdf,
        UTType(filenameExtension: "cbz"),
        UTType(filenameExtension: "mobi"),
        UTType(filenameExtension: "azw3"),
        UTType(filenameExtension: "azw"),
        UTType(filenameExtension: "prc"),
    ].compactMap { $0 }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(model.books) { book in
                        NavigationLink(value: book.id) {
                            VStack(alignment: .leading, spacing: 6) {
                                CoverView(url: model.coverURL(for: book.id))
                                Text(book.title).font(.callout).lineLimit(2)
                                Text(book.authors).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: CoverView.size.width, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .navigationTitle("Library")
            .navigationDestination(for: UUID.self) { bookID in
                if let reader = model.readerModel(for: bookID) {
                    ReaderScreen(model: reader, settings: settings)
                        .onDisappear { model.readerClosed() }
                } else {
                    ContentUnavailableView("Can't open this book",
                        systemImage: "book.closed",
                        description: Text("No readable format is available on this device."))
                }
            }
            .searchable(text: $model.searchText, prompt: "Title, author, description")
            .toolbar {
                ToolbarItem {
                    Picker("Sort", selection: $model.sort) {
                        Text("Title").tag(BookSort.titleSort)
                        Text("Recent").tag(BookSort.recentlyAdded)
                        Text("Author").tag(BookSort.authorSort)
                    }
                }
                ToolbarItem {
                    Button("Quarantine", systemImage: "exclamationmark.triangle") {
                        showQuarantine = true
                    }
                    .disabled(model.quarantined.isEmpty)
                }
                #if os(iOS)
                ToolbarItem {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
                #endif
                ToolbarItem(placement: .primaryAction) {
                    Button("Import", systemImage: "plus") { showImporter = true }
                        .disabled(!model.isReady)
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.bookTypes,
                          allowsMultipleSelection: true) { result in
                if case let .success(urls) = result {
                    Task { await model.importFiles(urls) }
                }
            }
            #if os(iOS)
            .sheet(isPresented: $showSettings) { SettingsView(settings: settings) }
            #endif
            .sheet(isPresented: $showQuarantine) {
                QuarantineList(items: model.quarantined)
            }
            .alert("Already in your library?",
                   isPresented: .init(get: { !model.pendingIdentifierMatches.isEmpty },
                                      set: { _ in })) {
                Button("Attach to existing book") { Task { await model.resolveIdentifierMatch(attach: true) } }
                Button("Import as new book") { Task { await model.resolveIdentifierMatch(attach: false) } }
                Button("Cancel", role: .cancel) { model.cancelPendingIdentifierMatch() }
            } message: {
                Text(model.pendingMatchMessage)
            }
            .alert("Error", isPresented: .init(get: { model.lastError != nil },
                                               set: { if !$0 { model.dismissError() } })) {
                Button("OK") { model.dismissError() }
            } message: { Text(model.lastError ?? "") }
        }
    }
}

/// The whole cover, scaled to fit its space and standing on the bottom edge like a book on a shelf.
private struct CoverView: View {
    static let size = CGSize(width: 140, height: 200)
    let url: URL?
    var body: some View {
        Group {
            if let url, let data = try? Data(contentsOf: url) {
                #if os(macOS)
                if let img = NSImage(data: data) {
                    Image(nsImage: img).resizable().scaledToFit()
                } else { placeholder }
                #else
                if let img = UIImage(data: data) {
                    Image(uiImage: img).resizable().scaledToFit()
                } else { placeholder }
                #endif
            } else { placeholder }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .shadow(radius: 2)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .bottom)
    }
    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            .overlay(Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.secondary))
    }
}

private struct QuarantineList: View {
    let items: [ImportItemRecord]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(items) { item in
                VStack(alignment: .leading) {
                    Text((item.sourceDisplayPath as NSString).lastPathComponent).font(.body)
                    Text(item.userMessage).font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("Not Imported")
            .toolbar { ToolbarItem { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        // A List in a macOS sheet has no intrinsic size; without this the rows are invisible.
        .frame(minWidth: 420, minHeight: 320)
        #endif
    }
}
