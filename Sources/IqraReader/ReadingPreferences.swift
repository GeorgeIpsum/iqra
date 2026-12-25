import Foundation

public enum ThemeChoice: String, Codable, CaseIterable, Sendable {
    case system, light, sepia, grey, dark, black

    public func theme(systemIsDark: Bool) -> ReaderTheme {
        switch self {
        case .system: systemIsDark ? .dark : .light
        case .light: .light
        case .sepia: .sepia
        case .grey: .grey
        case .dark: .dark
        case .black: .black
        }
    }
}

/// The reading settings the user chose: one set of values, shared by every book.
public struct ReadingPreferences: Codable, Equatable, Sendable {
    public static let fontSizeRange = 70...200
    public static let lineHeightRange = 1.0...2.2

    public var theme: ThemeChoice = .system
    public var fontSizePercent = ReaderSettings.default.fontSizePercent
    public var fontFamily: String?
    public var lineHeight = ReaderSettings.default.lineHeight
    public var justify = ReaderSettings.default.justify
    public var flow = ReaderSettings.default.flow
    public var pdfTwoPage = false

    public init() {}

    /// Each field stands alone: one that is missing or unreadable (a version that saved more,
    /// or less, than this one knows) takes its default and the rest are kept.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? { try? values.decode(T.self, forKey: key) }
        self.init()
        theme = read(.theme) ?? theme
        fontSizePercent = (read(.fontSizePercent) ?? fontSizePercent).clamped(to: Self.fontSizeRange)
        fontFamily = read(.fontFamily)
        lineHeight = (read(.lineHeight) ?? lineHeight).clamped(to: Self.lineHeightRange)
        justify = read(.justify) ?? justify
        flow = read(.flow) ?? flow
        pdfTwoPage = read(.pdfTwoPage) ?? pdfTwoPage
    }

    /// - Parameters:
    ///   - stored: this type's own JSON.
    ///   - legacy: the JSON saved before M6, which held the theme as colours. Used only when
    ///     there is no `stored`.
    public init(stored: Data?, legacy: Data?) {
        let decoder = JSONDecoder()
        if let stored {
            self = (try? decoder.decode(Self.self, from: stored)) ?? Self()
        } else if let legacy {
            // Same field names, except that `theme` is an object here and so reads as missing.
            self = (try? decoder.decode(Self.self, from: legacy)) ?? Self()
            let colours = (try? decoder.decode(LegacyTheme.self, from: legacy))?.theme
            theme = [ThemeChoice.light, .sepia, .dark].first { $0.theme(systemIsDark: false) == colours } ?? .system
        } else {
            self.init()
        }
    }

    private struct LegacyTheme: Decodable { let theme: ReaderTheme }

    public func readerSettings(systemIsDark: Bool) -> ReaderSettings {
        ReaderSettings(fontSizePercent: fontSizePercent, fontFamily: fontFamily, lineHeight: lineHeight,
                       justify: justify, theme: theme.theme(systemIsDark: systemIsDark), flow: flow,
                       pdfTwoPage: pdfTwoPage)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
