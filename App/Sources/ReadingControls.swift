import SwiftUI
import IqraReader

/// The reading settings as form rows, shared by the Settings screen and the reader's popover.
struct ReadingControls: View {
    enum Rows {
        case all          // Settings
        case reflowable   // the popover over an EPUB or Kindle book
        case pdf          // the popover over a PDF, where text settings do nothing
    }

    @Bindable var settings: AppSettings
    let rows: Rows

    var body: some View {
        Picker("Theme", selection: $settings.reading.theme) {
            ForEach(ThemeChoice.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        if rows != .pdf {
            Stepper("Text size: \(settings.reading.fontSizePercent)%",
                    value: $settings.reading.fontSizePercent, in: ReadingPreferences.fontSizeRange, step: 10)
            Stepper(value: $settings.reading.lineHeight, in: ReadingPreferences.lineHeightRange, step: 0.1) {
                Text("Line height: \(String(format: "%.1f", settings.reading.lineHeight))")
            }
            Toggle("Justify text", isOn: $settings.reading.justify)
            Picker("Layout", selection: $settings.reading.flow) {
                Text("Pages").tag(ReaderSettings.Flow.paginated)
                Text("Scroll").tag(ReaderSettings.Flow.scrolled)
            }
        }
        if rows != .reflowable {
            Toggle("Two-page PDFs", isOn: $settings.reading.pdfTwoPage)
        }
    }
}

private extension ThemeChoice {
    var label: String {
        switch self {
        case .system: "Match system"
        case .light: "Light"
        case .sepia: "Sepia"
        case .grey: "Grey"
        case .dark: "Dark"
        case .black: "Black"
        }
    }
}
