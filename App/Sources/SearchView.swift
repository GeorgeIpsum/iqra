// App/Sources/SearchView.swift
import SwiftUI
import IqraReader

struct SearchView: View {
    @Bindable var model: ReaderViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            #if os(macOS)
            // `.searchable` + `.onSubmit(of: .search)` never fires inside a macOS sheet
            // (Return did nothing, so every search showed "No Results"). A plain field does.
            TextField("Search", text: $model.searchQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit { model.runSearch() }
                .padding([.horizontal, .top])
            #endif
            List {
                ForEach(model.searchHits) { hit in
                    Button { model.goToHit(hit); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            (Text(hit.excerptPre) + Text(hit.excerptMatch).bold() + Text(hit.excerptPost))
                                .font(.callout).lineLimit(3)
                            if let label = hit.sectionLabel, !label.isEmpty {
                                Text(label).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                if model.isSearching { HStack { ProgressView(); Text("Searching…") } }
                else if model.searchHits.isEmpty, let searched = model.searchedQuery {
                    ContentUnavailableView.search(text: searched)
                }
            }
            .navigationTitle("Find in Book")
            #if os(iOS)
            .searchable(text: $model.searchQuery, placement: .navigationBarDrawer(displayMode: .always))
            .onSubmit(of: .search) { model.runSearch() }
            #endif
            .toolbar { ToolbarItem { Button("Done") { model.clearSearch(); dismiss() } } }
        }
        #if os(macOS)
        // A List in a macOS sheet has no intrinsic size; without this the sheet collapses to
        // its title and Done button and the rows are invisible.
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}
