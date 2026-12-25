# M6 Part 1 — Settings and Import Matching: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give iqra a settings screen, make duplicate detection work across formats, and clear the rough edges from the M5 smoke pass.

**Architecture:** Logic lives in the packages, where it can be tested: identifier forms in IqraCore; matching, migration and import-item handling in IqraLibrary; stored preferences, themes and PDF spreads in IqraReader. The app adds one shared `AppSettings` object that the Settings screen, the Appearance popover and the open reader all use.

**Tech Stack:** Swift 5.10, SwiftUI, GRDB 7, PDFKit, WKWebView with vendored foliate-js, XCTest, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-25-m6a-settings-import-design.md`

## Global Constraints

- iOS 17.0 and macOS 14.0 minimum.
- Do not edit anything under `Sources/IqraReader/Vendor/`. `ReaderAssets/bridge.js` is ours.
- IqraReader and IqraLibrary never import each other.
- CPU and RAM are limited. Check `uptime` first; run builds and tests with `nice -n 10` and `-j 4` (`xcodebuild`: `-jobs 4`). One agent at a time.
- Work on branch `m6a-settings-import`. Commit with explicit paths, no attribution lines, no push.
- Files in `~/Downloads/iqra-samples` are never committed; tests reach them only through `SampleCorpus`.
- Never touch the real library under `~/Library/Containers/pro.tilli.iqra`, except by running the app in Task 9.
- After adding a file to `App/Sources`, run `cd App && xcodegen generate`.

## Review Focus

Likely to bite a reader, and easy to miss. Each is pinned by a test in the task named.

1. An EPUB listing several identifiers (a UUID and an unlabelled ISBN): both are kept, and the ISBN matches. (Task 1)
2. A library whose stored rows include the same ISBN written two ways for one book: the migration leaves one row and does not fail. (Task 2)
3. Settings saved by a newer version (unknown theme name, out-of-range size): the bad field takes its default and the rest survives. (Task 4)
4. PDFs of one page, two pages, or with a lone last page: paging stops at the end and progress reaches 100 %. (Task 5)
5. Two quick Contents jumps, or a jump to a target that doesn't exist: the spinner still goes away. (Task 6)

---

### Task 1: One written form per identifier

**Files:**
- Create: `Sources/IqraCore/BookIdentifierForms.swift`
- Modify: `Sources/IqraLibrary/Import/EPUBMetadataExtractor.swift` (the `"identifier"` case), `Sources/IqraLibrary/Import/MOBIMetadataExtractor.swift` (`identifiers(in:)`; delete `normalisedISBN`, `maxISBNTextBytes`)
- Test: `Tests/IqraCoreTests/BookIdentifierFormsTests.swift` (new), `Tests/IqraLibraryTests/EPUBMetadataExtractorTests.swift`, `Tests/IqraLibraryTests/MOBIMetadataExtractorTests.swift`

**Interfaces:**
- Produces, in `extension BookIdentifier`:
  - `static func classify(_ raw: String, scheme: String? = nil) -> BookIdentifier`, returning type `"isbn"`, `"uuid"` or `"other"`
  - `func normalised() -> BookIdentifier`: `"isbn"` re-classifies with scheme `"isbn"`, `"uuid"` with none, any other type returns `self`

- [ ] **Step 1: Write the failing core tests**

```swift
func testISBNForms() {
    let isbn = BookIdentifier(type: "isbn", value: "9780306406157")
    let forms: [(String, String?)] = [
        ("9780306406157", nil), ("978-0-306-40615-7", nil), ("978 0 306 40615 7", "ISBN"),
        ("978\u{2013}0\u{2013}306\u{2013}40615\u{2013}7", nil),       // en dashes
        ("urn:isbn:9780306406157", nil), ("URN:ISBN:0-306-40615-2", nil), ("isbn:0306406152", nil),
        ("0-306-40615-2", "ISBN"), ("0306406152", "isbn-10"), (" 9780306406157\n", nil),
    ]
    for (raw, scheme) in forms { XCTAssertEqual(.classify(raw, scheme: scheme), isbn, raw) }
    XCTAssertEqual(.classify("0 8044 2957 x", scheme: "isbn"),
                   BookIdentifier(type: "isbn", value: "9780804429573"))
}

func testNotISBNs() {
    for (raw, scheme) in [("0306406152", nil),                 // unlabelled ISBN-10
                          ("9780306406158", nil), ("978-0-306-40615-8", "ISBN"), // bad check digit
                          ("4006381333931", nil),              // valid EAN-13, not 978/979
                          ("com.example.book-1", nil), ("", "isbn")] as [(String, String?)] {
        XCTAssertEqual(.classify(raw, scheme: scheme), BookIdentifier(type: "other", value: raw), raw)
    }
}

func testUUIDForms() {
    let uuid = BookIdentifier(type: "uuid", value: "6f9619ff-8b86-d011-b42d-00c04fc964ff")
    for raw in ["6F9619FF-8B86-D011-B42D-00C04FC964FF", "urn:uuid:6f9619ff-8b86-d011-b42d-00c04fc964ff",
                "calibre:6F9619FF-8B86-D011-B42D-00C04FC964FF"] {
        XCTAssertEqual(.classify(raw), uuid, raw)
    }
}

func testNormalisedIsStable() {
    XCTAssertEqual(BookIdentifier(type: "uuid", value: "9781003410126").normalised(),
                   BookIdentifier(type: "isbn", value: "9781003410126"))
    let other = BookIdentifier(type: "other", value: "9780306406157")
    XCTAssertEqual(other.normalised(), other)
    for raw in ["0-306-40615-2", "urn:uuid:6F9619FF-8B86-D011-B42D-00C04FC964FF", "abc"] {
        let once = BookIdentifier.classify(raw, scheme: "isbn")
        XCTAssertEqual(once.normalised(), once, raw)
    }
}
```

- [ ] **Step 2:** Run `nice -n 10 swift test -j 4 --filter BookIdentifierFormsTests`. Expected: build fails, `classify` is not a member.
- [ ] **Step 3: Implement.** A value is labelled as an ISBN when `scheme` lower-cased starts with `isbn`, or it has an `urn:isbn:` or `isbn:` prefix. Strip spaces and any of `-` U+2010–U+2013. Skip the ISBN check for values over 64 UTF-8 bytes (they can be nearly a whole file). Only ASCII digits count, plus a final `X` in an ISBN-10. `other` keeps `raw` exactly.
- [ ] **Step 4:** Run the same filter. Expected: PASS.
- [ ] **Step 5: Write the failing extractor tests.** In the EPUB tests, an OPF with `<dc:identifier>urn:uuid:6F9619FF-8B86-D011-B42D-00C04FC964FF</dc:identifier>`, `<dc:identifier>9780306406157</dc:identifier>` and `<dc:identifier>com.example.x</dc:identifier>` gives, in order, the `uuid`, `isbn` and `other` identifiers in the forms above. In the MOBI test at lines 124–139, change the two ISBN-10 expectations to `9780306406157` and `9780804429573`; `"978-0-306-40615-8"` and `"B00EXAMPLE"` still give `[]`.
- [ ] **Step 6:** Run `--filter "EPUBMetadataExtractorTests|MOBIMetadataExtractorTests"`. Expected: the new and changed assertions fail.
- [ ] **Step 7: Use `classify` in both extractors.** EPUB passes `currentScheme`. MOBI passes scheme `"isbn"` for EXTH 104 and none for 112 and 113, drops `other`, and drops repeats.
- [ ] **Step 8:** Run the same filter. Expected: PASS, including the time-limited hostile-EXTH tests.
- [ ] **Step 9: Commit:** `feat: one written form for ISBNs and UUIDs across extractors`

### Task 2: Matching rule and migration

**Files:**
- Create: `Sources/IqraLibrary/Import/DuplicateMatching.swift`
- Modify: `Sources/IqraLibrary/Import/ImportPipeline.swift` (`importFile`, `dedupe`), `Sources/IqraLibrary/Database/LibraryStore.swift` (`insertBook`), `Sources/IqraLibrary/Database/DatabaseManager.swift` (migration `v2`)
- Test: `Tests/IqraLibraryTests/MOBIImportTests.swift`, `Tests/IqraLibraryTests/LibraryStoreTests.swift`, `Tests/IqraLibraryTests/DatabaseManagerTests.swift`

**Interfaces:**
- Consumes: `BookIdentifier.normalised()`
- Produces:
  - `public enum DuplicateMatching: String, CaseIterable, Sendable { case isbn, isbnOrUUID }`
  - `importFile(at:resolution:matching:sourceBookmark:)` with `matching: DuplicateMatching = .isbn`
  - `DatabaseManager.migrator` becomes `internal`

- [ ] **Step 1: Write the failing tests**
  - `testEPUBAndMOBISharingAnISBNAsk`: import `Fixtures.makeEPUB(title: "One", author: "A", isbn: "978-0-306-40615-7", dir: dir)`, then a `MOBIFixture` with `isbn = "0306406152"`; expect `.needsUserDecision(existingBookID:)` for the EPUB's book.
  - `testUUIDsMatchOnlyWhenChosen`: `makeEditions { $0.source = "calibre:6F9619FF-8B86-D011-B42D-00C04FC964FF" }`; the second file is `.imported` by default. In a second test with a fresh pipeline, `matching: .isbnOrUUID` gives `.needsUserDecision`.
  - `testOtherIdentifiersNeverMatch`: two EPUBs whose only identifier is `com.example.same` both import with `.isbnOrUUID`.
  - `testInsertBookStoresNormalisedIdentifiersOnce` in the store tests: metadata with `("isbn", "0-306-40615-2")` and `("uuid", "9780306406157")` stores exactly one row, `isbn 9780306406157`.
  - `testV2RewritesStoredIdentifiers`: migrate a queue to `"v1"` (with the `fts` ATTACH, as `inMemory()` does), insert one book with rows `uuid 9781003410126`, `isbn 978-1-003-41012-6`, `uuid urn:uuid:6F9619FF-8B86-D011-B42D-00C04FC964FF`, `uuid com.example.x`, and a second book with `isbn 9781003410126`; migrate fully. Expect book one to hold exactly `isbn 9781003410126`, `uuid 6f9619ff-8b86-d011-b42d-00c04fc964ff`, `other com.example.x`; book two unchanged; two books.
- [ ] **Step 2:** Run `--filter "MOBIImportTests|LibraryStoreTests|DatabaseManagerTests"`. Expected: build fails on `matching:`.
- [ ] **Step 3: Implement.** `dedupe` compares normalised `isbn` identifiers, plus `uuid` ones under `.isbnOrUUID`; never `other`. `insertBook` normalises and drops repeats, which also covers books re-adopted from an old `metadata.json`. Migration `v2` rewrites rows one book at a time and deletes repeats; it leaves `metadata.json` files alone.
- [ ] **Step 4:** Run the same filter, then `--filter ReconciliationSweepTests`. Expected: PASS.
- [ ] **Step 5: Commit:** `feat: match duplicates across formats, optionally by UUID`

### Task 3: "Not Imported" entries that read well and clear themselves

**Files:**
- Modify: `Sources/IqraLibrary/Import/ImportPipeline.swift` (`upsertImportItem`), `Sources/IqraLibrary/Database/Records.swift`
- Test: `Tests/IqraLibraryTests/ImportPipelineTests.swift`, `Tests/IqraLibraryTests/RecordsTests.swift`

**Interfaces:**
- Produces: `ImportItemRecord.userMessage: String`

- [ ] **Step 1: Write the failing tests**
  - `testUserMessages`, with the exact strings:

```swift
"Protected by DRM, so iqra can't open it."                                        // quarantined, drmProtected
"iqra doesn't support this kind of file."                                         // quarantined, unsupportedFormat
"The file is damaged or can't be read."                                           // quarantined, corruptContainer
"The import didn't finish. Try importing it again."                               // failed
"Waiting for your answer about a possible duplicate. Import it again to choose."  // pending
```

  - `testReimportClearsOldEntriesForThatPath`: junk bytes at `a.epub` are quarantined, then the file is replaced with a valid EPUB and imported; `store.recoveryItems()` is empty. An entry for a different path stays.
  - `testRepeatedCancelKeepsOneEntry`: importing the same ISBN clash twice with `.ask` leaves one `pending` row; `.attach` then leaves none.
  - `testExactDuplicateClearsOldEntries`: a `failed` row for the path of a file already in the library goes away when it is imported again (`.skippedExactDuplicate`).
- [ ] **Step 2:** Run `--filter "ImportPipelineTests|RecordsTests"`. Expected: build fails on `userMessage`.
- [ ] **Step 3: Implement.** When a row is written with any status except `importing`, delete other rows with the same `sourceDisplayPath` and status `quarantined`, `failed` or `pending`, in the same transaction. An unknown status or reason uses the "didn't finish" sentence.
- [ ] **Step 4:** Run the same filter. Expected: PASS, including the crash-simulation tests.
- [ ] **Step 5: Commit:** `feat: readable import problems that clear after a re-import`

### Task 4: Stored reading preferences and themes

**Files:**
- Create: `Sources/IqraReader/ReadingPreferences.swift`
- Modify: `Sources/IqraReader/Locator.swift` (`ReaderTheme`, `ReaderSettings`)
- Test: `Tests/IqraReaderTests/ReadingPreferencesTests.swift` (new), `Tests/IqraReaderTests/MOBINavigatorFeatureTests.swift`

**Interfaces:**
- Produces:
  - `ReaderTheme.grey` (`#3a3a3c` / `#e0e0e0`), `ReaderTheme.black` (`#000000` / `#c8c8c8`)
  - `public enum ThemeChoice: String, Codable, CaseIterable, Sendable { case system, light, sepia, grey, dark, black }` with `func theme(systemIsDark: Bool) -> ReaderTheme`
  - `ReaderSettings.pdfTwoPage: Bool` (init default `false`, last parameter)
  - `public struct ReadingPreferences: Codable, Equatable, Sendable` with `theme: ThemeChoice`, `fontSizePercent: Int`, `fontFamily: String?`, `lineHeight: Double`, `justify: Bool`, `flow: ReaderSettings.Flow`, `pdfTwoPage: Bool`; `init()` gives theme `.system` and otherwise today's defaults
  - `init(stored: Data?, legacy: Data?)` and `func readerSettings(systemIsDark: Bool) -> ReaderSettings`

- [ ] **Step 1: Write the failing tests**
  - `testThemes`: each case gives the colours above; `.system` gives `.dark` when `systemIsDark`, else `.light`.
  - `testLegacySettingsCarryOver`: `legacy` holds the JSON today's app writes, `{"lineHeight":1.6,"theme":{"background":"#f4ecd8","foreground":"#5b4636"},"justify":true,"fontSizePercent":130,"flow":"scrolled"}`; expect theme `.sepia`, 130, 1.6, `true`, `.scrolled`, `pdfTwoPage == false`. Light and dark colours give `.light` and `.dark`.
  - `testMissingAndBadFieldsTakeDefaults`: `stored` of `{"fontSizePercent":130}` keeps 130 and defaults the rest; `{"theme":"neon","fontSizePercent":900,"lineHeight":1.6}` gives theme `.system`, size 200, line height 1.6.
  - `testStoredWinsOverLegacy`, `testNothingStoredGivesDefaults`, `testRoundTrip`.
  - In the feature tests, run the existing `testDarkThemeOverridesBookColours` checks for `.grey` and `.black` too; paragraph colour is `rgb(224, 224, 224)` and `rgb(200, 200, 200)`.
- [ ] **Step 2:** Run `--filter ReadingPreferencesTests`. Expected: build fails, type not found.
- [ ] **Step 3: Implement.** Decode each field on its own, so one bad value never discards the rest. Clamp size to 70–200 and line height to 1.0–2.2. Leave `ReaderSettingsStore` in the app alone; Task 7 removes it.
- [ ] **Step 4:** Run `--filter "ReadingPreferencesTests|MOBINavigatorFeatureTests|LocatorTests|EPUBNavigatorAppearanceTests"`. Expected: PASS.
- [ ] **Step 5: Commit:** `feat: stored reading preferences with Match system, Grey and Black`

### Task 5: Two-page PDFs

**Files:**
- Modify: `Sources/IqraReader/PDFNavigator.swift`, `Sources/IqraReader/NavigatorProtocols.swift`, `App/Sources/NavigatorFactory.swift` (pass `settings`)
- Create: `Sources/IqraReader/BookmarkMatching.swift`
- Test: `Tests/IqraReaderTests/PDFNavigatorTests.swift`, `Tests/IqraReaderTests/BookmarkMatchingTests.swift` (new)

**Interfaces:**
- Consumes: `ReaderSettings.pdfTwoPage`
- Produces:
  - `PDFNavigator.init?(bookID:bookFileURL:initialLocator:settings:)` with `settings: ReaderSettings = .default`
  - `PDFNavigator.updateLayout(for size: CGSize)`, called by the app whenever the reading area changes size
  - `nonisolated static func spread(containing page: Int, pageCount: Int) -> [Int]`
  - `@MainActor public protocol MultiPageVisible: AnyObject { var visiblePages: [Int] { get } }`, adopted by `PDFNavigator`
  - `public func bookmark(in annotations: [Annotation], at locator: Locator, visiblePages: [Int]) -> Annotation?`

- [ ] **Step 1: Write the failing tests**

```swift
func testSpreads() {
    XCTAssertEqual(PDFNavigator.spread(containing: 0, pageCount: 6), [0])
    XCTAssertEqual(PDFNavigator.spread(containing: 1, pageCount: 6), [1, 2])
    XCTAssertEqual(PDFNavigator.spread(containing: 2, pageCount: 6), [1, 2])
    XCTAssertEqual(PDFNavigator.spread(containing: 5, pageCount: 6), [5])   // lone last page
    XCTAssertEqual(PDFNavigator.spread(containing: 0, pageCount: 1), [0])
    XCTAssertEqual(PDFNavigator.spread(containing: 1, pageCount: 2), [1])
}
```

  - `testTwoPageNeedsAWideArea`: with `pdfTwoPage` on, `updateLayout` with 900×600 gives `displayMode == .twoUp`, `displaysAsBook == true`; 600×900 gives `.singlePage`. With it off, 900×600 gives `.singlePage`.
  - `testRightHandPageSurvivesSpreadSwitch`: 5 pages, go to page 2, turn two-page on, let pending main-actor work run, turn it off; last reported `spineIndex` is 2 throughout and `pdfView.currentPage` is page 2 at the end.
  - `testNextMovesByASpread`: 5 pages in a spread layout; from page 0, `next()` reports 1, then 3, then stays at 3; `prev()` reports 1, then 0. At `[3, 4]` the reported `totalProgression` is 1.0.
  - `testThemeAppliesOnOpen`: opening with the sepia theme sets `pdfView.backgroundColor` to `PlatformColor(hex: "#f4ecd8")` before any `apply`.
  - Bookmark tests: with `visiblePages: [1, 2]` and the locator on page 1, a bookmark on page 2 is found and a highlight on page 2 is not; with `visiblePages: []`, only an equal `anchorKey` matches (EPUB behaviour as now).
- [ ] **Step 2:** Run `--filter "PDFNavigatorTests|BookmarkMatchingTests"`. Expected: build fails.
- [ ] **Step 3: Implement.** The navigator keeps its own anchor page. `goTo`, `next` and `prev` set it; `next` and `prev` go to the first page of the neighbouring spread. A `PDFViewPageChanged` event changes it only when PDFKit's current page is outside the anchor's visible pages. The saved locator carries the anchor in `spineIndex` and the last visible page's fraction in `totalProgression`. After changing `displayMode`, go back to the anchor page and report a relocate. `visiblePages` is the spread in two-page layout, else the anchor alone. Same mode in, nothing touched: resizing must not re-scroll.
- [ ] **Step 4:** Run `--filter "PDF|BookmarkMatchingTests"`. Expected: PASS.
- [ ] **Step 5: Commit:** `feat: two-page PDFs that keep the reader's page`

### Task 6: Tell the app when the reader is busy

**Files:**
- Modify: `Sources/IqraReader/ReaderAssets/bridge.js` (`goTo`), `Sources/IqraReader/NavigatorProtocols.swift`, `Sources/IqraReader/EPUBNavigator.swift`, `Sources/IqraReader/Comic/ComicNavigator.swift`
- Test: `Tests/IqraReaderTests/EPUBNavigatorTests.swift`, `Tests/IqraReaderTests/ComicNavigatorTests.swift`

**Interfaces:**
- Produces: `NavigatorDelegate.navigator(isBusy: Bool)`, with an empty default. Only `EPUBNavigator` sends it. Bridge message: `{ type: 'busy', busy: true|false }`.

- [ ] **Step 1: Write the failing tests**
  - `testJumpReportsBusyThenIdle`: after load, go to the second chapter's href; `isBusy` values are `[true, false]`.
  - `testOverlappingAndBadJumpsEndIdle`: call `goTo(cfi:)` three times without waiting, the last one `"no-such-file.xhtml"`; the last value is `false`, and `true` is sent once per busy period.
  - `testComicWithoutPagesFails`: a CBZ holding only `readme.txt` reports `didFail("This comic has no pages.")` and no relocate. Use a recorder that records failures; the existing one fails the test.
- [ ] **Step 2:** Run `--filter "EPUBNavigatorTests|ComicNavigatorTests"`. Expected: the new tests fail.
- [ ] **Step 3: Implement.** Count jumps in flight in `bridge.js`; post `busy: true` on 0 → 1 and `busy: false` on 1 → 0, in a `finally`. After the web content process restarts, `EPUBNavigator` reports `isBusy: false`, because the page that would have said so is gone.
- [ ] **Step 4:** Run the same filter. Expected: PASS.
- [ ] **Step 5: Commit:** `feat: report slow jumps and empty comics`

### Task 7: Settings screen and shared settings

**Files:**
- Create: `App/Sources/AppSettings.swift`, `App/Sources/SettingsView.swift`, `App/Sources/ReadingControls.swift`
- Delete: `App/Sources/ReaderSettingsStore.swift`
- Modify: `App/Sources/IqraApp.swift`, `LibraryView.swift`, `LibraryViewModel.swift`, `ReaderScreen.swift`, `ReaderViewModel.swift`

**Interfaces:**
- Consumes: Tasks 2–5
- Produces: `@Observable @MainActor final class AppSettings` with `var reading: ReadingPreferences`, `var duplicateMatching: DuplicateMatching`, `var systemIsDark: Bool`, `var readerSettings: ReaderSettings { get }`. `ReaderViewModel.apply(_ settings: ReaderSettings)` replaces its `settings` property.

The app target has no tests, so each step ends in a build:
`uptime; nice -n 10 xcodebuild -project App/iqra.xcodeproj -scheme iqra -destination 'platform=macOS' -jobs 4 build`, expected `BUILD SUCCEEDED`.

- [ ] **Step 1: `AppSettings`.** Load with `ReadingPreferences(stored:legacy:)` from keys `reading.preferences.v2` and `reader.settings.v1`; never write the old key. Store matching under `import.duplicateMatching`. Save on change. `IqraApp` owns one instance and passes it to the library model and views. The root view sets `systemIsDark` from `colorScheme` with `.onChange(of:initial: true)`.
- [ ] **Step 2: Reader wiring.** `ReaderViewModel` takes its opening `ReaderSettings` as an init parameter; `ReaderScreen` calls `model.apply` from `.onChange(of: settings.readerSettings)`. Remove `ReaderSettingsStore` and the reader's private `ThemeChoice`.
- [ ] **Step 3: Controls and screens.** `ReadingControls` holds the rows in the design's order, with labels exactly: `Theme` (`Match system`, `Light`, `Sepia`, `Grey`, `Dark`, `Black`), `Text size: N%`, `Line height: N.N`, `Justify text`, `Layout` (`Pages`, `Scroll`), `Two-page PDFs`. It takes which rows to show: Settings shows all; the popover shows all but the PDF row, or only theme and PDF in a PDF. `SettingsView` has `Reading` and `Importing`; on macOS a `Settings` scene with two tabs, on iOS a sheet with `Done` from a `Settings` gear (`gearshape`) in the library toolbar. Importing is a picker, `Ask about duplicates when books share`, with `an ISBN` and `an ISBN or a UUID`.
- [ ] **Step 4: Import.** `LibraryViewModel` passes `settings.duplicateMatching` to `importFile`, reading it on the main actor before the detached batch. The prompt's title becomes `Already in your library?` and its message `“<file name>” looks like another copy of “<book title>”, which is already in your library.` `QuarantineList` shows `item.userMessage`. After a prompt is answered, reload `quarantined`.
- [ ] **Step 5:** Run `cd App && xcodegen generate`, then build. Expected: `BUILD SUCCEEDED`.
- [ ] **Step 6: Commit:** `feat: settings screen shared with the Appearance popover`

### Task 8: Loading, bookmarks on spreads, and covers

**Files:**
- Modify: `App/Sources/ReaderScreen.swift`, `ReaderViewModel.swift`, `PDFReaderView.swift`, `LibraryView.swift` (`CoverView`)

**Interfaces:**
- Consumes: `navigator(isBusy:)`, `MultiPageVisible`, `bookmark(in:at:visiblePages:)`, `PDFNavigator.updateLayout(for:)`

- [ ] **Step 1: Loading.** `ReaderViewModel.isOpening` starts `true` and turns `false` on the first relocate or failure; `isJumping` follows `isBusy` and also clears on failure. While opening, cover the reading area with the theme's background and a `ProgressView`. While jumping, show a `ProgressView` over the page only once it has lasted 300 ms, without blocking clicks.
- [ ] **Step 2: Bookmarks.** `isCurrentPositionBookmarked` and `toggleBookmarkAtCurrentPosition` both use `bookmark(in:at:visiblePages:)`, the toggle still reading fresh annotations from the database.
- [ ] **Step 3: PDF size.** `PDFReaderView` reports the size of the page area, not counting the thumbnail strip, to `updateLayout(for:)` at first and on every change.
- [ ] **Step 4: Covers.** Scale to fit within 140 × 200, aligned to the bottom; rounded corners and shadow follow the image, not the empty space. The link's clickable area is the tile.
- [ ] **Step 5:** Build for macOS, then with `-destination 'generic/platform=iOS Simulator'`. Expected: `BUILD SUCCEEDED` twice.
- [ ] **Step 6: Commit:** `feat: loading indicator, spread-aware bookmarks, whole covers`

### Task 9: Verify and record

**Files:**
- Modify: `docs/superpowers/plans/2026-07-12-m1-followups.md`, `CLAUDE.md` (one sentence: settings screen and matching rule)

- [ ] **Step 1:** Run `nice -n 10 swift test -j 4`. Expected: 0 failures.
- [ ] **Step 2: Mac smoke pass** in the real app. Keep its window on the right of the external display and use background control. Quit the app and back up the `iqra` folder in its Application Support to the scratchpad before the first launch, since that launch migrates the real library. Check: the saved theme carried over; a Settings change shows in an open book and in the popover; Match system; a two-page PDF, including a right-hand page and its bookmark; the wide `famouspaintings` cover; the spinner on `Around the World`; a spare EPUB and MOBI sharing an ISBN raising the prompt (Cancel it, so the library is unchanged).
- [ ] **Step 3:** In the follow-ups doc, mark done: settings screen, selectable matching, ISBN forms, PDF spread toggle, wide covers, loading indicator, raw quarantine names, prompt file name. Correct the two EXTH 129 notes: the Alice files have no cover record at all. Add what the pass did not cover.
- [ ] **Step 4: Commit:** `docs: record M6 part 1 and its smoke pass`
