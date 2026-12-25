import XCTest
@testable import IqraReader

final class ReadingPreferencesTests: XCTestCase {
    private func stored(_ json: String) -> ReadingPreferences {
        ReadingPreferences(stored: Data(json.utf8), legacy: nil)
    }

    func testThemes() {
        let expected: [(ThemeChoice, String, String)] = [
            (.light, "#ffffff", "#1a1a1a"), (.sepia, "#f4ecd8", "#5b4636"), (.grey, "#3a3a3c", "#e0e0e0"),
            (.dark, "#121212", "#d6d6d6"), (.black, "#000000", "#c8c8c8"),
        ]
        for (choice, background, foreground) in expected {
            for dark in [true, false] {
                XCTAssertEqual(choice.theme(systemIsDark: dark),
                               ReaderTheme(background: background, foreground: foreground), "\(choice)")
            }
        }
        XCTAssertEqual(ThemeChoice.system.theme(systemIsDark: true), .dark)
        XCTAssertEqual(ThemeChoice.system.theme(systemIsDark: false), .light)
    }

    func testDarkThemes() {
        XCTAssertEqual([ReaderTheme.light, .sepia, .grey, .dark, .black].map(\.isDark),
                       [false, false, true, true, true])
    }

    func testNothingStoredGivesDefaults() {
        let preferences = ReadingPreferences(stored: nil, legacy: nil)
        XCTAssertEqual(preferences, ReadingPreferences())
        XCTAssertEqual(preferences.theme, .system)
        XCTAssertEqual(preferences.readerSettings(systemIsDark: false), .default)
        XCTAssertFalse(preferences.pdfTwoPage)
    }

    /// The JSON the app wrote before M6 under `reader.settings.v1`.
    func testLegacySettingsCarryOver() {
        func legacy(_ background: String, _ foreground: String) -> ReadingPreferences {
            ReadingPreferences(stored: nil, legacy: Data("""
                {"lineHeight":1.6,"theme":{"background":"\(background)","foreground":"\(foreground)"},\
                "justify":true,"fontSizePercent":130,"flow":"scrolled"}
                """.utf8))
        }
        let sepia = legacy("#f4ecd8", "#5b4636")
        XCTAssertEqual(sepia.theme, .sepia)
        XCTAssertEqual(sepia.fontSizePercent, 130)
        XCTAssertEqual(sepia.lineHeight, 1.6)
        XCTAssertTrue(sepia.justify)
        XCTAssertEqual(sepia.flow, .scrolled)
        XCTAssertFalse(sepia.pdfTwoPage)
        XCTAssertEqual(legacy("#ffffff", "#1a1a1a").theme, .light)
        XCTAssertEqual(legacy("#121212", "#d6d6d6").theme, .dark)
    }

    func testMissingAndBadFieldsTakeDefaults() {
        var expected = ReadingPreferences()
        expected.fontSizePercent = 130
        XCTAssertEqual(stored(#"{"fontSizePercent":130}"#), expected)

        let odd = stored(#"{"theme":"neon","fontSizePercent":900,"lineHeight":1.6,"justify":"yes"}"#)
        XCTAssertEqual(odd.theme, .system)
        XCTAssertEqual(odd.fontSizePercent, 200)
        XCTAssertEqual(odd.lineHeight, 1.6)
        XCTAssertFalse(odd.justify)
        XCTAssertEqual(stored("not json"), ReadingPreferences())
    }

    func testStoredWinsOverLegacy() {
        let preferences = ReadingPreferences(stored: Data(#"{"theme":"black"}"#.utf8),
                                             legacy: Data(#"{"fontSizePercent":150}"#.utf8))
        XCTAssertEqual(preferences.theme, .black)
        XCTAssertEqual(preferences.fontSizePercent, 100)
    }

    func testRoundTrip() throws {
        var preferences = ReadingPreferences()
        preferences.theme = .grey
        preferences.fontSizePercent = 80
        preferences.lineHeight = 1.9
        preferences.justify = true
        preferences.flow = .scrolled
        preferences.fontFamily = "Georgia"
        preferences.pdfTwoPage = true
        XCTAssertEqual(ReadingPreferences(stored: try JSONEncoder().encode(preferences), legacy: nil), preferences)

        let settings = preferences.readerSettings(systemIsDark: false)
        XCTAssertEqual(settings, ReaderSettings(fontSizePercent: 80, fontFamily: "Georgia", lineHeight: 1.9,
                                                justify: true, theme: .grey, flow: .scrolled, pdfTwoPage: true))
    }
}
