import Foundation
import Observation
import IqraLibrary
import IqraReader

/// Everything the user can set, in one place: the Settings screen, the reader's Appearance
/// popover and the open book all use this object, so a change in one shows in the others.
@Observable @MainActor
final class AppSettings {
    private static let readingKey = "reading.preferences.v2"
    private static let legacyReadingKey = "reader.settings.v1"   // written before M6; read, never written
    private static let matchingKey = "import.duplicateMatching"

    var reading: ReadingPreferences {
        didSet {
            if reading != oldValue, let data = try? JSONEncoder().encode(reading) {
                defaults.set(data, forKey: Self.readingKey)
            }
        }
    }

    var duplicateMatching: DuplicateMatching {
        didSet { defaults.set(duplicateMatching.rawValue, forKey: Self.matchingKey) }
    }

    /// Kept current by the root view; decides what "Match system" looks like.
    var systemIsDark = false

    /// What a navigator should show right now.
    var readerSettings: ReaderSettings { reading.readerSettings(systemIsDark: systemIsDark) }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        reading = ReadingPreferences(stored: defaults.data(forKey: Self.readingKey),
                                     legacy: defaults.data(forKey: Self.legacyReadingKey))
        duplicateMatching = defaults.string(forKey: Self.matchingKey).flatMap(DuplicateMatching.init) ?? .isbn
    }
}
