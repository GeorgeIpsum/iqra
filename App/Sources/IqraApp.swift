import SwiftUI
import IqraLibrary

@main
struct IqraApp: App {
    @State private var settings: AppSettings
    @State private var model: LibraryViewModel

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _model = State(initialValue: LibraryViewModel(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            RootView(settings: settings, model: model)
        }
        #if os(macOS)
        Settings { SettingsView(settings: settings) }
        #endif
    }
}

private struct RootView: View {
    let settings: AppSettings
    let model: LibraryViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LibraryView(model: model, settings: settings)
            .onChange(of: colorScheme, initial: true) { _, scheme in settings.systemIsDark = scheme == .dark }
            .task { await model.start() }
    }
}
