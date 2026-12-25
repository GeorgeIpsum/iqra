import SwiftUI
import IqraLibrary

/// The macOS Settings window, or a sheet from the library on iPhone and iPad.
struct SettingsView: View {
    @Bindable var settings: AppSettings
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    #endif

    var body: some View {
        #if os(macOS)
        TabView {
            Form { ReadingControls(settings: settings, rows: .all) }
                .formStyle(.grouped)
                .tabItem { Label("Reading", systemImage: "book") }
            Form { matchingPicker.pickerStyle(.radioGroup) }
                .formStyle(.grouped)
                .tabItem { Label("Importing", systemImage: "square.and.arrow.down") }
        }
        .frame(width: 440, height: 320)
        #else
        NavigationStack {
            Form {
                Section("Reading") { ReadingControls(settings: settings, rows: .all) }
                Section("Importing") { matchingPicker }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #endif
    }

    private var matchingPicker: some View {
        Picker("Ask about duplicates when books share", selection: $settings.duplicateMatching) {
            Text("an ISBN").tag(DuplicateMatching.isbn)
            Text("an ISBN or a UUID").tag(DuplicateMatching.isbnOrUUID)
        }
    }
}
