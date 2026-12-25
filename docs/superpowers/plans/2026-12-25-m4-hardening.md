# M4 Hardening Pass Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the ten "M4 final whole-branch review — post-merge tickets (triaged Minor)" in `docs/superpowers/plans/2026-07-12-m1-followups.md`. No new features except lighting up the already-built manga RTL layout.

**Architecture:** No structural change. Package boundaries hold: IqraReader never imports IqraLibrary, so the ComicInfo `Manga` parse is a small self-contained helper in IqraReader, following the existing `isImage` duplication precedent. The vendored foliate-js pin `78914ae` is not modified.

**Tech Stack:** Swift 5.10, PDFKit, ZIPFoundation, SwiftUI. No new dependencies.

**Status:** Drafted 2026-12-25 from a read-only investigation of `main` at `79a374f`. Nothing in this plan was built or run; see "Not verified" at the end.

## Findings that change the tickets

- **Manga/RTL — wrong location, and riskier than Minor.** `ComicInfoParser` lives in `Sources/IqraLibrary/Import/ComicMetadataExtractor.swift` (internal, title only), not in `ComicExtractor.swift`. `ComicExtractor` (IqraReader) never opens `ComicInfo.xml` at all and hardcodes `"ltr"` at line 41. IqraReader may not import IqraLibrary, so the fix is a small parser inside IqraReader, not "read one more field". Three follow-on risks:
  - Already-extracted caches have `"ltr"` baked into `manifest.json`, so the fix never reaches a comic that was opened before, unless the manifest is versioned.
  - The RTL branch of `ComicReaderView` has never executed (paging plus `scrollPosition` restore under `.rightToLeft`).
  - `ReaderScreen`'s arrow keys are hardcoded left=prev / right=next, which is backwards for manga.
- **`PDFNavigator.deinit` — inert as written.** The search `Task` at `PDFNavigator.swift:204` captures `self` strongly (implicit self), so `deinit` cannot run while the task is alive. `searchTask?.cancel()` in `deinit` can never cancel anything. The plan adds the line as documentation-level hygiene and says so; closing the ticket as won't-fix is equally defensible. No meaningful failing test exists.
- **`fatalError` — there are two.** Line 81 is the one in the ticket; line 84 has `guard case let .rejected(reason) = extraction else { fatalError("unreachable") }`. Both go away with one exhaustive `switch`.
- **EPUB `spineIndex: 0` — needs a bridge change.** The vendored `view.search()` wrapper drops `index` from whole-book results (it yields only `{label, subitems}`, `view.js:563`). The index must be recovered in `bridge.js` via `view.resolveCFI(cfi).index`; the vendored pin stays untouched. `ReaderViewModel.goToTOC` builds the same `spineIndex: 0` locator for EPUB hrefs at line 247; that is not ticketed and is left alone.
- **Partial eviction — check every page, not a spot-check.** One `fileExists` per page is cheap and already runs off-main inside `Task.detached`. A spot-check would still miss single-file eviction.
- **Three tickets have no possible failing test.** `PlatformColor` (access control), `canSelectText` and the CFI comments (app target has no test target), and the `ComicPageCell` placeholder (private SwiftUI view in the app). They are gated by build plus the owed manual smoke pass.
- **Confirmed accurate as written:** quad filter (`PDFAnnotationMapping.swift:35`), `canSelectText` (`ReaderViewModel.swift:35`, zero consumers), stale CFI comments (lines 107 and 256–259), `PlatformColor` (only used inside IqraReader, at `PDFAnnotationMapping.swift:41,50` and `PDFNavigator.swift:190`).

## Global Constraints

- **Precondition for Tasks 3 and 6:** the uncommitted `IQRADIAG` logging in `Sources/IqraReader/PDFNavigator.swift` and `App/Sources/ReaderViewModel.swift` must be removed (separately) first. Tasks 1, 2, 4, 5 touch no dirty file and can start immediately.
- Always `git add` explicit paths. Never `git add -A`: the tree holds an unrelated CBZ file-picker fix in `App/Sources/LibraryView.swift` and the untracked `Tests/IqraReaderTests/ZZTempTOCDiagnostic.swift`.
- All six tasks are file-disjoint, so they are logically parallelisable. They share one `.build` directory, so **run them serially** unless each agent gets its own worktree. Use the per-task `--filter` command while iterating; run full `swift test` once at the end.
- Zero-warning builds. One commit per task, conventional-commit subjects.
- When done, strike the ten bullets in `2026-07-12-m1-followups.md` (Task 7).

| Task | Tickets | Files | Blocked by |
|---|---|---|---|
| 1 Comic extraction | manga RTL, partial eviction | `Comic/ComicExtractor.swift`, `Comic/ComicManifest.swift` | — |
| 2 Comic view | decode-failure placeholder, RTL arrow keys | `App/Sources/ComicReaderView.swift`, `App/Sources/ReaderScreen.swift` | — (manual check needs Task 1) |
| 3 PDF | quad filter, `PlatformColor`, deinit | `PDFAnnotationMapping.swift`, `PDFNavigator.swift` | diagnostics removal |
| 4 Import | `fatalError` routing | `Import/ImportPipeline.swift` | — |
| 5 EPUB search | `spineIndex: 0` | `ReaderAssets/bridge.js`, `EPUBNavigator.swift` | — |
| 6 View-model cleanup | `canSelectText`, CFI comments | `App/Sources/ReaderViewModel.swift` | diagnostics removal |
| 7 Close out | docs | `2026-07-12-m1-followups.md` | 1–6 |

---

### Task 1: Comic extraction — Manga reading direction + partial-eviction detection

**Files:**
- Modify: `Sources/IqraReader/Comic/ComicExtractor.swift` (`extractCBZ`, `loadManifest`, new `readingDirection(comicInfoXML:)`)
- Modify: `Sources/IqraReader/Comic/ComicManifest.swift` (add `schemaVersion`)
- Test: `Tests/IqraReaderTests/ComicExtractorTests.swift`, `Tests/IqraReaderTests/ComicNavigatorTests.swift`

**Behaviour:**
- `extractCBZ` finds `ComicInfo.xml` and reads `<Manga>`. Match on last path component, case-insensitively, skipping `__MACOSX/`. Only the value `YesAndRightToLeft` (trimmed, case-insensitive) yields `"rtl"`. `Yes`, `No`, `Unknown`, an absent element, an absent file, or malformed XML all yield `"ltr"`.
- `ComicManifest` gains `public var schemaVersion: Int`, with `public static let currentSchemaVersion = 2` and an init parameter defaulting to it. Old manifests lack the key, fail to decode, and are re-extracted. That is how existing caches pick up the direction.
- `loadManifest` returns nil when any of these hold: decode fails; `schemaVersion != currentSchemaVersion`; `pages.count != pageCount`; any page file is missing from `cacheDir`. `ComicNavigator.loadAndStart` already re-extracts on nil, so it needs no change.

- [ ] **Step 1: Write the failing tests.** In `ComicExtractorTests`, give `makeCBZ` a `comicInfo: String = "<ComicInfo/>"` parameter. The current helper hardcodes `uncompressedSize: Int64(12)`; switch it to the data's `count`. Add:
  - `testMangaRightToLeftYieldsRTLManifest` — CBZ with `<ComicInfo><Manga>YesAndRightToLeft</Manga></ComicInfo>`. Assert `manifest.readingDirection == "rtl"` and `loadManifest(from:)?.readingDirection == "rtl"`.
  - `testMangaYesNoAbsentOrMalformedStaysLTR` — loop over `<Manga>Yes</Manga>`, `<Manga>No</Manga>`, `<ComicInfo/>`, and `<ComicInfo><Manga>` (truncated). Assert `"ltr"` each time.
  - `testLoadManifestReturnsNilWhenAPageFileIsMissing` — extract 3 pages, remove `0001.jpg`, assert `loadManifest(from:)` is nil.
  - `testLoadManifestRejectsPreVersionManifest` — hand-write `{"pageCount":1,"pages":[{"index":0,"fileName":"0000.jpg"}],"readingDirection":"ltr"}` plus a `0000.jpg` into a dir. Assert nil.

  In `ComicNavigatorTests` add `testReextractsWhenAPageFileWasEvicted`: `ComicExtractor.extractCBZ` into the cache, delete one page file, start a navigator on that cache. After load, assert `nav.pages.count == 5` and every `nav.pages[i].url` exists.
- [ ] **Step 2: Run to verify failure.** `swift test --filter ComicExtractorTests` — the RTL and both `loadManifest` tests fail; the LTR test passes already.
- [ ] **Step 3: Implement** per Behaviour. The parser is an `XMLParserDelegate` collecting characters inside `Manga`, mirroring `ComicInfoParser.title` in `ComicMetadataExtractor.swift`. Update the `loadManifest` doc comment.
- [ ] **Step 4: Run.** `swift test --filter ComicExtractorTests` then `swift test --filter ComicNavigatorTests`.
- [ ] **Step 5: Commit.** `git commit -m "fix: parse ComicInfo Manga direction; re-extract comics with evicted pages or stale manifests"`
- [ ] **Step 6 (ticket 11, found in the 2026-12-25 smoke pass): comic title is a UUID.** `ComicNavigator.loadAndStart` reports `cbz.deletingPathExtension().lastPathComponent` as the title, but the app hands it the managed copy `<formatID>.cbz`, so the reader title bar shows a UUID. The navigator does not know the book's title: report `title: nil`. Failing test first in `ComicNavigatorTests`: `testDoesNotReportManagedFileNameAsTitle` — recorder captures the `navigatorDidLoad` title; assert it is nil. Task 6 supplies the catalogue title in the view model. Commit: `git commit -m "fix: comic navigator no longer reports the managed file name as the title"`

### Task 2: Comic view — decode-failure placeholder + RTL arrow keys

**Files:**
- Modify: `App/Sources/ComicReaderView.swift` (`ComicPageCell`)
- Modify: `App/Sources/ReaderScreen.swift` (`.onKeyPress` block, lines 108–111)

No unit test is possible: the app target has no test target and the cell is a private view. The gate is a build plus manual check.

- [ ] **Step 1: Three-state cell.** Replace `@State private var image: CGImage?` with a private enum `Phase { case loading, loaded(CGImage), failed }`. In `.task(id: url)`, after the cancellation guard, set `.loaded(cg)` or `.failed`. `.onDisappear` resets to `.loading`. Render `.loading` as `Color.black` (unchanged) and `.failed` as a secondary-styled `Label("Couldn't load this page", systemImage: "exclamationmark.triangle")` centred on black.
- [ ] **Step 2: Arrow keys follow reading direction.** In `ReaderScreen`, compute `let rtlComic = (model.navigator as? ComicNavigator)?.readingDirection == "rtl"`. Left arrow calls `next()` when `rtlComic`, else `prev()`; right arrow is the mirror. Toolbar Previous/Next stay semantic.
- [ ] **Step 3: Build.** `cd App && xcodegen generate && xcodebuild -project iqra.xcodeproj -scheme iqra -destination 'platform=macOS' build`
- [ ] **Step 4: Manual (fold into the owed M4 smoke pass).**
  - A CBZ with one garbage `.jpg` among valid pages shows the placeholder on that page only.
  - A CBZ with `<Manga>YesAndRightToLeft</Manga>` pages right-to-left, restores to a non-zero page on reopen, and left arrow advances.
- [ ] **Step 5: Commit.** `git commit -m "fix: distinct placeholder for undecodable comic pages; arrow keys follow manga direction"`

### Task 3: PDF — degenerate-quad filter, internal `PlatformColor`, deinit hygiene

**Files:**
- Modify: `Sources/IqraReader/PDFAnnotationMapping.swift` (`anchor(from:in:)`, typealias)
- Modify: `Sources/IqraReader/PDFNavigator.swift` (`deinit`)
- Test: `Tests/IqraReaderTests/PDFAnnotationMappingTests.swift`

**Behaviour:**
- New internal pure helper `static func quads(fromLineBounds rects: [CGRect]) -> [[Double]]` drops rects where `isNull || isEmpty` and maps the rest through `quad(from:)`. `anchor` uses it in place of `.filter { $0.count == 8 }`; the existing `guard !quads.isEmpty` then returns nil for a fully degenerate selection.
- Known limit, unchanged: a cross-page selection anchors to its first page only.
- `public typealias PlatformColor` becomes internal on both platform branches. No public signature mentions it.
- `deinit` gains `searchTask?.cancel()` with a one-line comment saying it is inert while the task captures `self` strongly, and only matters if search becomes truly async with a weak capture.

- [ ] **Step 1: Write the failing tests.**
  - `testQuadsFromLineBoundsDropsDegenerateRects` — input `[.zero, CGRect(x: 10, y: 20, width: 100, height: 12), CGRect(x: 5, y: 5, width: 0, height: 12)]`. Assert exactly one quad, whose `rect(from:)` round-trips to the middle rect.
  - `testAnchorNeverCarriesEmptyQuads` — a 2-page fixture from `PDFFixtures.makePDF`. `findString` a hit on each page, `sel0.add(sel1)`, take the anchor. Assert `pageIndex == 0` and that every quad has a non-empty `rect(from:)`.
- [ ] **Step 2: Run to verify failure.** `swift test --filter PDFAnnotationMappingTests` — the helper test fails to compile (red).
- [ ] **Step 3: Implement** the helper, the `anchor` change, the typealias change, and the deinit line.
- [ ] **Step 4: Run.** `swift test --filter PDFAnnotationMappingTests`, then `swift test --filter PDFNavigatorTests` and `swift test --filter PDFSearchTests` as regression. The app build (Task 2 Step 3 command) proves nothing outside IqraReader used `PlatformColor`.
- [ ] **Step 5: Commit.** `git commit -m "fix: drop degenerate PDF highlight quads; make PlatformColor internal; cancel search task in deinit"`

### Task 4: Import — no `fatalError` in format routing

**Files:**
- Modify: `Sources/IqraLibrary/Import/ImportPipeline.swift` (`importFile`, lines 76–88)
- Test: `Tests/IqraLibraryTests/ImportPipelineTests.swift`

**Behaviour:**
- Extract the routing into `static func extractMetadata(fileURL: URL, formatType: FormatType) -> ExtractionResult` (internal). `.cbr` and `.mobi` return `.rejected(.unsupportedFormat)`.
- Replace the `guard case .extracted … else { guard case .rejected … else { fatalError } }` with an exhaustive `switch extraction`. The `.rejected(reason)` arm does the existing quarantine upsert and return.
- The sniff guard at line 66 stays; it is now defence in depth, not the only barrier.

- [ ] **Step 1: Write the failing test.** `testFormatRoutingRejectsFormatsWithoutAnExtractor`: for `.cbr` and `.mobi`, `XCTAssertEqual(ImportPipeline.extractMetadata(fileURL: dir.appendingPathComponent("x"), formatType: t), .rejected(.unsupportedFormat))`.
- [ ] **Step 2: Run to verify failure.** `swift test --filter ImportPipelineTests` — compile failure (red).
- [ ] **Step 3: Implement.** Confirm `grep -n fatalError Sources/IqraLibrary` returns nothing.
- [ ] **Step 4: Run.** `swift test --filter ImportPipelineTests` and `swift test --filter ComicImportTests` (`testCBRStillQuarantined` must stay green).
- [ ] **Step 5: Commit.** `git commit -m "fix: quarantine instead of crashing when a format has no metadata extractor"`

### Task 5: EPUB search hits carry the real spine index

**Files:**
- Modify: `Sources/IqraReader/ReaderAssets/bridge.js` (`search`, lines 192–205)
- Modify: `Sources/IqraReader/EPUBNavigator.swift` (`"searchHit"` case, line 195)
- Test: `Tests/IqraReaderTests/EPUBNavigatorSearchTests.swift`

**Behaviour:**
- In the bridge, add a small `spineIndexOf(cfi)` that returns `view.resolveCFI(cfi)?.index` inside try/catch, giving a non-negative integer or `null`. Include `spineIndex` in both `searchHit` posts.
- In Swift, use `Locator(spineIndex: dict["spineIndex"] as? Int ?? 0, cfi: cfi, totalProgression: 0)`.
- Do not edit `Vendor/foliate-js`.

- [ ] **Step 1: Write the failing test.** In `testSearchFindsHitsAcrossSectionsAndNavigates`, after the existing hit assertions, add `XCTAssertEqual(Set(rec.hits.map { $0.locator.spineIndex }), [0, 1])`. The fixture has "needle" in `c1.xhtml` and `c2.xhtml`.
- [ ] **Step 2: Run to verify failure.** `swift test --filter EPUBNavigatorSearchTests` — fails with `[0]`. This is a WKWebView test, the slowest filter in the plan.
- [ ] **Step 3: Implement** bridge and Swift changes.
- [ ] **Step 4: Run.** `swift test --filter EPUBNavigatorSearchTests`
- [ ] **Step 5: Commit.** `git commit -m "fix: EPUB search hit locators carry the hit's spine index"`

### Task 6: ReaderViewModel cleanup — dead flag and stale comments

**Files:**
- Modify: `App/Sources/ReaderViewModel.swift`

No behaviour change and no test; the gate is the app build.

- [ ] **Step 1: Delete `canSelectText`** (line 35). Nothing reads it; the selection bar gates on `currentSelection != nil`, and only `TextSelectable` navigators emit selections. Alternative if the reviewer prefers explicit capability gating: keep it and change `ReaderScreen.swift:62` to `if model.canSelectText, let sel = model.currentSelection`. Pick one, not both.
- [ ] **Step 2: Fix comments.**
  - Line 107 becomes "Idempotent: navigators key overlays by anchor (EPUB: CFI; PDF: annotation id), so re-adding is a redraw, not a dupe."
  - Lines 256 and 259: "at the same CFI" becomes "at the same anchor"; "idempotency by CFI" becomes "idempotency by `anchorKey`".
- [ ] **Step 2b (ticket 11): catalogue title fallback.** In `navigatorDidLoad`, when the navigator's title is nil or blank, use the book's catalogue title (read once in `init?` from `LibraryStore`). Fixes comics (Task 1 Step 6) and PDFs with no title attribute. No app test target; gate is build plus the manual check that the comic reader's title bar reads "test-comic".
- [ ] **Step 3: Build.** Task 2 Step 3 command.
- [ ] **Step 4: Commit.** `git commit -m "chore: remove dead canSelectText; refresh anchorKey comments; fall back to catalogue title"`

### Task 7: Close out

- [ ] **Step 1:** `swift test` (full suite, once) plus the app build.
- [ ] **Step 2:** In `docs/superpowers/plans/2026-07-12-m1-followups.md`, mark the ten bullets done with commit hashes. Add the two manual checks from Task 2 Step 4 to the "Manual smoke test — M4 OWED" section.
- [ ] **Step 3: Commit.** `git commit -m "docs: close M4 hardening tickets"`

---

## Not verified (plan was drafted without building or running)

1. **`searchTask?.cancel()` in the nonisolated `deinit`.** Expected to compile warning-free under Swift 5.10, because the same deinit already reads `pageObserver`. Unconfirmed; if it warns, use `nonisolated(unsafe)` as `ReaderViewModel.observationTask` does.
2. **`view.resolveCFI(cfi)` for search-result CFIs.** By reading `epub.js:688` it returns synchronously with a correct `index`; not exercised in WKWebView.
3. **`PDFSelection.bounds(for:)` on an off-page line.** The ticket's claim that it returns a zero rect is unconfirmed, as is whether `sel0.add(sel1)` yields per-page lines from `selectionsByLine()`. The pure-helper test does not depend on this; `testAnchorNeverCarriesEmptyQuads` does and may need adjusting.
4. **SwiftUI RTL paging.** Whether `ScrollView` paging plus `scrollPosition(id:)` restore behaves under `.rightToLeft` is unknown; this path has never run. It is the main reason the manga ticket is not really Minor, and it is manual-only.
5. **ComicRack `Manga` values.** `Unknown` / `No` / `Yes` / `YesAndRightToLeft` come from memory of the schema, not from a file in the repo.
6. **`PlatformColor` consumers.** Grep finds none in `App/Sources`; only `xcodebuild` proves it.
7. **Line numbers in the two dirty files.** `PDFNavigator.swift` and `ReaderViewModel.swift` are quoted from the dirty tree of 2026-12-25 and will shift by a few lines once the `IQRADIAG` edits are removed.
