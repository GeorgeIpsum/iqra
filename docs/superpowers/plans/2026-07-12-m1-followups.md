# M1 Follow-ups (ticketed from the final whole-branch review)

Source: final review of branch `m1-catalogue-core` (d8a8959..4c6f565), verdict
"ready to merge" with these items consciously deferred. Schedule the Early-M2
block at the start of M2 (EPUB reading) or as a short M1.5 hardening pass.

## Early M2 (correctness/UX seams the reviewer flagged as real)

1. ~~**import_item crash/pending reconciliation + bookmark persistence.**
   Sweep gains a phase that marks stale `importing` rows `failed`; recovery UI
   query includes `pending`; `sourceBookmark` (security-scoped) actually stored
   at first upsert so retry can re-access files under sandbox.~~
   **DONE (M2)** — `ec80bc7` (import_item crash recovery, pending rows in
   recovery UI, source bookmarks).
2. ~~**Sweep reconciles sidecar-ahead-of-DB formats for KNOWN books** (attach
   crash window leftovers; also `.partial` temp-file cleanup and adoption
   passing through the dedupe ladder to avoid duplicate books on retry).~~
   **DONE (M2)** — `2dc7afd` (sweep reconciles attach-crash leftovers, stale
   partials, duplicate orphans), `4f4a915` (isolate duplicate-hash check).
3. ~~**Thumbnail backfill:** sweep adoption runs ThumbnailPipeline from the
   folder's cover.jpg; `coverURL(for:)` falls back to `paths.cover(bookID:)`
   when the Caches thumbnail is missing (Caches purge recovery).~~
   **DONE (M2)** — `5b6db4f` (thumbnail backfill on adoption and cover
   fallback after cache purge).
4. ~~**Off-main-actor import:** `importFiles` moves off the MainActor
   (ImportPipeline made Sendable-safe or dispatched); streaming SHA-256 in
   `sha256Hex` (currently whole-file `Data(contentsOf:)`).~~
   **DONE (M2)** — `b9e315a` (streaming SHA-256 and off-main-actor batch
   import).

## M2 app-shell polish batch

- Conflict alert shows the filename; queued-alert re-present verified in the
  smoke test; debounced search; search respects selected sort + live-updates;
  async CoverView loading; sweep off the launch MainActor path; dual-alert
  contention check.
  (Status as of M2 close: **0/7 implemented** — Task 11 verified none of these
  landed during M2; they remain open. Do not mark done without code.)

## Deferred from M3 (branch m3-annotations-search)

M3 shipped annotation persistence (highlights in 5 colors, sticky notes, bookmarks) and reader-side in-book full-text search, both with complete EPUB navigator tests. These features remain open for M4 or later:

- **Catalogue FTS:** `content_fts` full-text search over the library catalogue is deferred (M3 shipped reader-side in-book search only; catalogue search remains by title/author prefix in the library UI).
- **In-text margin indicator for noted passages:** the annotation list shows the note glyph, but in-text glyphs at the margin are deferred (foliate single-style overlay; requires careful CSS isolation to avoid layout thrash).
- **Annotation export:** Markdown/CSV export of highlights and notes remains a M6 differentiator (M3 focused on read and inline edit).

## Deferred from M2 final whole-branch review (branch m2-epub-reading)

Merge verdict was "with fixes"; the merge-blockers were fixed (reader-VM
caching, mmap book reads, hostile-EPUB security test, deprecated-alias/ordering/
docs nits). These remain open for M3 or a hardening pass:

- **Reader open performance:** serve `book.epub` off the main thread (mmap is
  in place; the read + `didReceive` still run on the scheme-handler's main
  thread); cache the compiled `WKContentRuleList` app-wide instead of
  recompiling per navigator (`WKContentRuleListStore.lookUpContentRuleList`).
- **Whole-EPUB memory posture:** the design holds the book as bytes in Swift
  (now mmap'd) AND as a `Blob` in the content process (`useWebWorkers: false`);
  measure against a large image-heavy EPUB before trusting the smoke test on
  real books.
- **Test flakiness (confirmed):** a full `swift test` run intermittently shows
  1 failure that passes on rerun and under per-suite filtering — WebKit suites
  and the shared `WKContentRuleListStore.default()` identifier are the
  suspects. Named ticket: loop-run with full failure capture to identify the
  flaky test, then serialize the WebKit-backed tests.
- **Import batch serialization:** two quick file drops can spawn two concurrent
  `Task.detached` batches; the `@unchecked Sendable` contract assumes serial
  batches. Route batches through one actor/queue.
- **Crash-leak dispositions:** attach-crash between file-move and sidecar-write
  leaks an unreferenced format file no sweep phase reclaims; duplicate-orphan
  folders are re-skipped and re-counted every launch with no terminal state.
- **Reader test coverage:** hostile-EPUB test shipped (security HELD); still
  want direct `index.html`/`bridge.js` scheme-path resolver tests and an
  xcodebuild harness exercising the macOS `Contents/Resources` bundle layout.
- **macOS arrow-key paging** (`ReaderScreen.onKeyPress`) may be swallowed once
  the WKWebView is first responder — confirm in the smoke test.

## Manual smoke test — STILL OWED (M1 Task 12 Step 5 + M2 Task 11 Step 5)

Both milestones' human smoke passes are unrun. M2 adds: open an EPUB from the
library → it renders paginated → arrow keys / swipe turn pages → progress %
updates → quit mid-book → relaunch → reopen → position restored (± one page) →
appearance popover applies dark theme + larger text live → switch to Scroll
layout → TOC navigates to a chapter. On iOS Simulator: same book, swipe, rotate.

## M5 (branch m5-mobi)

M5 shipped MOBI 6 (`.mobi`, `.prc`, `.azw`) and KF8 (`.azw3`) support. Import
reads title, authors, publisher, description, language, ISBN and cover.
DRM quarantines as `drmProtected`; unsupported compression or a KF8 with no
EXTH as `unsupportedFormat`; corrupt files as `corruptContainer`. The reader
offers the same capabilities as EPUB (pagination, appearance, TOC, highlights,
notes, bookmarks, in-book search, position restore). Annotation re-anchoring
across reopen is proven by tests on a synthetic MOBI 6 and on a real KF8 file
from a local, uncommitted sample folder. Duplicate matching stays ISBN-only
(owner decision 2026-12-25). Library-wide content search (FTS) was
deliberately left out; it is not built for any format.

## M5 deferred

- **No automated coverage** for real combined MOBI 6 + KF8 files (only
  synthetic header-level tests), HUFF/CDIC compression, fixed-layout KF8, or
  real DRM-protected files.
- **Quarantine reasons show raw enum names** in the UI — done (branch `m6a-settings-import`).
- **A KF8 with no EXTH is quarantined** as unsupported.
- **DRM guard in the reader — done (branch `post-m5-cleanup`).** The
  bridge no longer walks EXTH itself: it checks the first header, lets
  foliate open the file, then checks the encryption field of the header
  foliate actually used (`testDRMFlaggedKF8HalfBehindShortBoundaryFailsWithError`,
  a 2-byte EXTH 121). **Import — done (branch `mobi-import-drm`):**
  `MOBIFile` now reads the EXTH 121 boundary the way foliate does (4 bytes
  u32, 2 bytes u16, otherwise the first byte), so such a file is
  quarantined at import (`testKF8HeaderBehindShortBoundaryIsClassified`).
- **Header-record copies in `MOBIFile` have no size cap** beyond file size.
- **Identifier de-duplication in `MOBIMetadataExtractor` is quadratic** in the
  number of distinct identifiers.
- **KF8 tests run only where the local sample folder exists**
  (`IQRA_SAMPLES_DIR` or `~/Downloads/iqra-samples`).
- **Alice `.azw3` sample cover** is a much smaller image than its `.mobi`
  twin — check visually.
- A pre-existing flaky EPUB annotation test was fixed (test-only) during M5.
- Record 0 is copied about 3 times during header parsing (bounded by file size).
- HTML entity decoding covers six named entities plus numeric, narrower than
  foliate's.
- With repeated EXTH 503/101/103/201 the library takes the first value and
  foliate the last; an unknown text encoding is CP-1252 in the library and
  UTF-8 in foliate.
- CP-1252 decoding is duplicated between `MOBIFile` and the extractor, and
  falls back to Latin-1 for the whole string.
- A MOBI 6 file with the EXTH flag set but no `EXTH` magic imports and then
  fails to open in the reader.
- A KF8 that declares no cover gets the first image the cover scan finds, which
  may be an interior one. (An earlier note here blamed an unread EXTH 129; that
  was wrong, see the Alice covers below.)
- An unreadable file is quarantined as `corruptContainer`.
- Corpus tests assume the owner's exact sample folder.
- `settledLocator` in the MOBI reader tests has no deadline.
- Pagination of a long single-section MOBI is untested.
- Done: EXTH values are capped at 64 per type.
- Pre-existing, not M5: the reader reloads unconditionally when the web content
  process terminates, so a file that kills it would loop.
- Annotations made on one attached format of a book are applied to another
  format of the same book if the first goes missing.

## Manual smoke test — M5 RUN 2026-12-25 (macOS, build of `e618d06`)

Run through the real app by computer control. **Passed:**

- Import picker accepts `.mobi` and `.azw3`; all eight samples imported in
  one go. Seven new tiles with covers, titles and authors; `Sway.azw3`
  raised the "Same identifier" prompt and **Attach to existing book** left
  one Sway tile holding both formats. Nothing quarantined.
- `Alices Adventures in Wonderland.azw3` (KF8) and `.mobi` (MOBI 6), each:
  pages turn, progress % moves, Contents lists twelve chapters and jumps,
  select → colour bar → highlight, bookmark, quit + relaunch → position,
  highlight and bookmark restored. The `.azw3` also had a note added and
  the Appearance text-size stepper reflowed the page with the highlight
  still on its text.
- `Around the World in 28 Languages`: Contents shows Māori, Tagalog,
  Japanese, Korean, Chinese, Vietnamese, Khmer, Tamil, Hindi and more
  correctly; the Hindi chapter renders; position restored on reopen.
- `famouspaintings`: images render.

**Not checked:**

- **Find in Book: was broken, fixed in `b1a1b71`.** On macOS Return never
  started a search for any format: `.searchable` + `.onSubmit(of: .search)`
  does not fire inside a sheet, and the panel showed "No Results" for any
  typed text. The macOS panel now uses a plain `TextField` with `.onSubmit`.
  Confirmed in the app on Alice `.azw3`: results list by chapter and a
  result click jumps to the passage. Still unchecked: `.mobi`, EPUB and PDF
  through the same panel, and **iOS, which still uses `.searchable` and may
  have the same fault**. No automated test (the app target has none).
- Appearance **theme** switch (only text size was exercised).
- No sample has a "Last, First" author, an EPUB sharing an ISBN with a
  MOBI, or a long single-section MOBI, so those reviewer checks stay open.
- iOS.

**Findings (none block import or reading):**

- **Dark theme did not override a book's own text colours — fixed
  (branch `post-m5-cleanup`).** Alice's chapter subtitles were dark blue on
  near-black and the Hindi body text in `Around the World` dark grey on
  near-black. On a dark theme the reader now forces inherited text colour
  and transparent box backgrounds on book content, with a fixed link
  colour; light and sepia are unchanged
  (`testDarkThemeOverridesBookColours`). Hindi chapter confirmed readable
  in the app.
- **`famouspaintings` lays out badly.** The book is built as fixed panels
  (sidebar + content box); in the paginated reader the text is squeezed
  into a narrow column inside a white box. Fixed-layout KF8 is not handled.
- **Slow first paint on the bigger books.** `Around the World` showed a
  blank page for several seconds on open and after a Contents jump, with
  no loading indicator; the MOBI books flash a white page before the dark
  theme applies. **Indicator — done (branch `m6a-settings-import`)**; it also covers the white flash.
- **Wide covers overflow their library tile.** The landscape
  `famouspaintings` cover is cropped ("OUS TINGS") and its button frame is
  353 pt wide, overlapping its neighbours. **Done (branch `m6a-settings-import`).**
- **The two Alice covers differ.** The `.azw3` shows a different (interior)
  illustration than the `.mobi`. Corrected in M6: the Alice files declare no
  cover at all (no EXTH 129, 201 or 202), so there is nothing to read and the
  library falls back to an image from the book. Not a bug to fix.
- The Appearance popover opened partly above the window's top edge while
  the app was in the background; not confirmed with the app frontmost.

## Noted for M6 (polish toward parity) — decided 2026-12-25

- **A settings screen — done (branch `m6a-settings-import`).** The app had no preferences window (macOS) or
  settings page (iOS); reader appearance is the only stored setting. M6
  builds the first one. Known tenants: more themes, the PDF two-page-spread
  toggle (deferred from M4), and the duplicate-matching rule below.
- **User-selectable duplicate matching — done (branch `m6a-settings-import`).** M5 keeps matching ISBN-only (owner
  decision). M6 adds a setting, at least "ISBN only" versus "ISBN or UUID":
  the rule itself is one condition in `ImportPipeline.dedupe` (it skips
  `"uuid"` identifiers today) plus tests for both modes. A "same title and
  author" option is a larger slice (normalisation, false positives) and is
  optional. The setting affects future imports only; merging books already
  imported as duplicates is a separate, bigger feature.
- **ISBN values are stored differently per format — done (branch `m6a-settings-import`)**, with migration `v2`
  for existing rows. The EPUB extractor stores
  the raw `dc:identifier` text; the MOBI extractor stores digits only
  (hyphens and spaces stripped, upper-cased). Dedupe compares exactly, so an
  EPUB with a hyphenated ISBN and a MOBI of the same book import as two books
  without a prompt; ISBN-10 and ISBN-13 of one book never match either. Fixing
  it means sharing one normaliser across extractors plus a one-off
  normalisation of existing `identifier` rows. Not done in M5 because M5 must
  not change EPUB import output.

## M6 part 1 (branch m6a-settings-import)

Settings screen (macOS Settings window, iOS sheet) sharing one set of reading
preferences with the Appearance popover; themes Match system, Light, Sepia,
Grey, Dark, Black; two-page PDFs; duplicate matching by ISBN or by ISBN and
UUID; canonical identifiers with migration `v2`; loading indicator; whole
covers; readable import messages.

**Mac smoke pass, 2026-12-25 (background control, real library, backed up
first).** Confirmed: migration `v2` refiled a stray ISBN and left every book
and annotation in place; the saved Dark theme carried over; a change in
Settings showed at once in the open book and the popover, and the reverse;
Match system showed dark on a dark Mac; the Social Psychology PDF opened as a
spread with its saved page and bookmark on the right-hand side, paged in
pairs, and kept its place on return to one page; wide covers whole; the
spinner on `Around the World`.

**Not covered by that pass:**

- The "Already in your library?" prompt on screen (needs the Open panel).
  Cross-format matching itself is unit-tested.
- Choosing a theme from the menu, and Match system on a light Mac or while
  the appearance changes.
- The "Not Imported" sheet with something in it, and an empty comic.
- iOS: built for the Simulator, never run.

**Deferred:**

- The Appearance popover opens over the text, not under its button.
- iOS may re-theme an open book for a moment when the app goes to the
  background under Match system. Suspected; check in the iOS pass.
- The library's toolbar button still says "Quarantine"; its sheet says "Not
  Imported".
- What happens after a failed open (the book is tried afresh next time) is app
  code without tests, checked by reading only.

**Fixed after the whole-branch review:** the reader page now runs one move at
a time and reports only the place it arrives at. Before, pressing Next while a
book opened could leave it covered and lose its place, a slow jump could
overtake a later one, some flawed books never opened, a theme chosen while a
book opened was lost, and a book that kept crashing the web process reloaded
for ever. The Next case was repeated in the real app.

## Before first user-visible release (pre-release schema edits are free)

- **Plan-level decision:** `identifier` / `book_contributor` / `book_tag` lack
  `applySeq`/tombstones. Current stance: they sync inside the Book record's
  payload (spec sync section). Final reviewer challenges this for M7; decide
  and, if needed, edit migration v1 BEFORE any build reaches users.
- **FTS rebuild path:** catalogue and fts DBs are separate ATTACHed files; WAL
  gives no cross-DB atomicity, and "FTS is rebuildable" has no rebuild code
  yet. Add a rebuild/consistency check before search correctness matters.

## Deferred from M3 final whole-branch review (branch m3-annotations-search)

Merge verdict was "with fixes"; the six merge-blockers were fixed (persist/
delete error surfacing, search-spinner reset on error, selection-bar edge
clamp, NoteEditor accessibility, tombstone + cross-section-overlay tests).
These remain open:

- ~~**M4 PRE-WORK (do BEFORE the PDF/comics navigators): capability-protocol
  split.** The spec mandates a base `Navigator` + `TextSelectable`/
  `RangeAnnotatable`/`Searchable` capability protocols so the UI can't offer
  highlighting on a CBZ page. M1–M3 put everything on one flat
  `NavigatorDelegate` + concrete `EPUBNavigator`. This must land before M4
  adds non-text navigators, not with them. Also fix the stale
  `NavigatorProtocols.swift` comment promising capability protocols "arrive
  with their features in M3/M4" — M3's features arrived without them.~~
  **DONE (M4)** — `38d97e3` (base `Navigator` + `TextSelectable`/
  `RangeAnnotatable`/`Searchable`/`AppearanceConfigurable` capability
  protocols; stale `NavigatorProtocols.swift` comment fixed), `288b07e`
  (format-neutral `ReaderViewModel` drives navigators by capability check).
  `EPUBNavigator` conforms to all four (M4 Task 1); PDF conforms to all
  four (M4 Task 3); `ComicNavigator` is base-only, as designed — CBZ pages
  aren't text-selectable, searchable, or annotatable (M4 Tasks 7–9).
- **Search-hit flood:** the bridge posts one message per hit and each does an
  @Observable List append; a common word in a full book = thousands of IPC
  round-trips + list diffs. foliate already yields hits batched per section
  (`subitems`) — post one message per section, or cap total hits (~500) with
  a "truncated" marker.
- **Search-result decorations cleared too eagerly:** tapping a result
  dismisses the sheet whose `onDismiss` calls `clearSearch()`, so the user
  lands on the passage with no visible match outline and loses query+results.
  Clear only on explicit Done.
- **createHighlight locator drops `spineHref`/`progressionInChapter`** (the
  bridge `selected` payload doesn't carry `spineHref`). The spec's composite
  locator wants it as the robust re-anchor key if a spine shifts — cheap to
  add now (bridge + Locator), annoying to backfill.
- **Bookmark identity is exact CFI-string equality:** change font size/width
  and the same page yields a different CFI (button reads un-bookmarked,
  toggle stacks a near-dup). Eventually use a fuzzy match (spine + progression
  tolerance).
- **NoteEditor Cancel doesn't revert a color change** (changeColor persists
  immediately). Apply color on Done, or rename the affordance.
- Minor polish carried from per-task reviews: selection-bar `onDismiss`
  unused (no tap-outside dismiss on native chrome); empty search query only
  clears on submit not live typing; highlights/bookmarks re-filtered per
  access in the list; `AnnotationStore.dbm` public (a `values(in:)`-wrapping
  method would hide `DatabaseManager`); dead `currentIndex` var in bridge.js
  (fix opportunistically); keyboard (Shift+Arrow) selection unreported
  (accessibility pass).

## Deferred from M4 (branch m4-pdf-comics)

M4 shipped the capability-protocol split (base `Navigator` +
`TextSelectable`/`RangeAnnotatable`/`Searchable`/`AppearanceConfigurable`),
PDFKit-backed PDF reading (read, two-page spread, outline TOC, search, text
highlights + notes, bookmarks), and CBZ comics (paged image viewer,
position, bookmarks) via a format-agnostic extract-to-cache + memory-
windowed pager. These remain open:

- **CBR (comic format):** the remaining comic archive format. Needs a
  vendored `Unrar.swift`, a non-OSI UnRAR license acknowledgment, and
  sequential (non-random-access) extraction — unlike CBZ's ZIP path, RAR
  doesn't support cheap random-access reads. The viewer/cache/model layers
  are already format-agnostic, so this is a clean later add, not a
  redesign.
- ~~**MOBI:** still open, targeted for M5.~~
  **DONE (M5)** — see "M5 (branch m5-mobi)" above.
- **PDF dark-mode page inversion:** deferred — dark mode currently only
  swaps the reader chrome background, not the rendered page content (no
  per-pixel inversion/recoloring of the PDF page itself).
- **PDF two-page-spread settings toggle — done (branch `m6a-settings-import`).** Was deferred: `PDFView.displayMode`
  spread support exists and works, but there's no user-facing settings
  control to switch it; wiring the toggle is UI polish, not a capability
  gap.

### M4 final whole-branch review — post-merge tickets (triaged Minor)

From the fable final review of `m4-pdf-comics` (2f47d2c..fix). The one
merge-blocking Important (synchronous CBZ extraction on the MainActor) was
fixed before merge. These were triaged as post-merge follow-ups:

**ALL DONE (2026-12-25, branch `m4-hardening`, plan
`2026-12-25-m4-hardening.md`)** — manga direction + partial eviction
`43a08db` (manifest is now versioned, so old caches re-extract); `fatalError`
routing `505fd10` (there were two); quad filter, `PlatformColor`, `deinit`
cancel `ac76623` (the off-page quads were `[inf × 8]` from a null rect, not
zero-area — worse than triaged); decode-failure placeholder + manga arrow keys
`2e46a78`; `canSelectText` and CFI comments `2cdca16`; EPUB search
`spineIndex` `683498b`. The `deinit` cancel is inert while the search task
captures `self` strongly; it is hygiene only. The bullets below are kept for
the record.

- **Manga / RTL reading direction unreachable:** `ComicInfoParser`
  (`ComicExtractor.swift`) hardcodes `readingDirection = "ltr"` and never
  reads ComicRack's `Manga` field, so `ComicReaderView`'s RTL layout
  (`layoutDirection`) can never trigger — manga read backwards. Parse the
  field to light up the existing view support.
- **`fatalError("unreachable")` in format routing** (`ImportPipeline.swift`,
  ~L81): truly unreachable today (the guard filters to epub/pdf/cbz) but a
  future guard-widening without a matching extractor becomes an import-path
  crash. Return `.quarantined(.unsupportedFormat)` instead.
- **`PDFAnnotationMapping.anchor` quad filter is a no-op:** the
  `.filter { $0.count == 8 }` can never reject anything (`quad(from:)` always
  returns 8 elements), so it doesn't filter the degenerate/zero-area quads it
  appears intended to (the cross-page all-zero-quad case). Filter on
  non-empty `rect(from:)` instead.
- **`canSelectText` is dead code** (`ReaderViewModel.swift:35`): defined,
  never consumed (the selection overlay gates on `currentSelection != nil`,
  which is safe since comics never emit selections). Consume it in the UI
  gate or delete it.
- **Stale "CFI" comments after the `anchorKey` rename**
  (`ReaderViewModel.swift:107,258`): still say "idempotency by CFI" / "keys
  overlays by CFI" though the path now serves PDF (keyed by annotation id).
- **Decode-failure vs still-decoding are both black** (`ComicReaderView.swift`
  `ComicPageCell`): a corrupt/missing page renders as permanent `Color.black`
  with no distinct "couldn't decode" placeholder.
- **`public typealias PlatformColor`** (`PDFAnnotationMapping.swift`) exports a
  collision-prone name from `IqraReader`'s public API — make it internal.
- **Partial cache eviction:** `ComicExtractor.loadManifest` only checks
  `manifest.json`; if the OS evicts individual page files but not the
  manifest, pages render permanently black with no re-extract. Spot-check a
  page file's existence, or re-extract on first missing page.
- **`PDFNavigator.deinit` doesn't cancel `searchTask`** — harmless while
  `findString` is synchronous; cheap hygiene alongside the observer removal.
- **EPUB `SearchHit.locator` carries `spineIndex: 0`** (`EPUBNavigator.swift`)
  — harmless today (EPUB `goTo` uses only the cfi) but a lurking wrong value
  if anything later reads `hit.locator.spineIndex` for EPUB.

### M4 hardening final review — deferred minors (2026-12-25)

The final review of `m4-hardening` found one Important (comic failure
placeholder invisible in light appearance — fixed on the branch) and these
Minors, left open:

- **Unbounded `ComicInfo.xml` read** (`ComicExtractor.extractCBZ`, also
  `ComicMetadataExtractor`): a hostile CBZ with a huge compressible
  `ComicInfo.xml` is inflated fully into memory. Skip entries over ~1 MB.
- **Reader and library pick `ComicInfo.xml` differently:** reader takes the
  first match at any depth, case-insensitive; library takes root-level exact
  name. Align them.
- **Quad filter passes non-finite rects** (`PDFAnnotationMapping.quads`):
  null/empty are dropped, but an infinite or NaN rect would still become a
  quad and fail to encode. Add an `isFinite` check.
- **`spineIndexOf` runs per search hit** (`bridge.js`): compute once per
  section in the `subitems` branch.
- **`ComicPageCell` failure is sticky** until the cell scrolls away and back;
  no retry.
- **Not judged, worth a decision:** RTL EPUBs keep left = previous (only
  comics swap arrow keys); whether the catalogue title should always win over
  a PDF's own title attribute; `goToTOC` still builds `spineIndex: 0` locators
  for EPUB; a zero-image comic opens blank with no message.

## Manual smoke test — M4 macOS pass RUN (2026-12-25)

Driven through the real sandboxed macOS build. **Passed:** PDF opens and
restores to a non-zero page; Next/Previous, progress %, thumbnail bar; in-PDF
links; outline TOC lists and jumps; select → color bar → highlight → note
editor; annotations list shows and navigates back; quit + relaunch restores
page, highlights and bookmark; CBZ import via the picker; comic pages,
bookmark, restore to a non-zero page after relaunch; no Find/Appearance chrome
on a comic.

**Bugs found and fixed:** Contents / Annotations / Find sheets collapsed to
title + Done on macOS (no intrinsic size) and the PDF selection bar was
vertically mirrored (the named risk was real) — both `09250d9`; comic reader
title was the managed file's UUID — `ce7667b` + `2cdca16`.

**Checked after the hardening pass:** comic title reads correctly; a v1 comic
cache re-extracts at schema v2; with the cached manifest hand-set to `rtl` the
pager lays out right-to-left, restores, and Next advances; a hand-corrupted
cached page shows the "Couldn't load this page" placeholder.

**Still owed:** in-book Find end-to-end (PDF and EPUB — submit a query, tap a
hit); arrow-key paging (PDF, EPUB, and left-advances in a manga); a real
`<Manga>YesAndRightToLeft</Manga>` CBZ imported through the app, including
swipe direction; memory and first-open on a 200+ MB comic; the whole pass on
iOS.

## Manual smoke test — M4 OWED (PDF + CBZ), with reviewer-named checks

(Original checklist, kept for the iOS pass. macOS status is in the section
above.)

Unrun by design (agents skip). On **macOS + iOS**: import a **PDF** → it
renders; page forward/back (arrows/swipe); thumbnail scrubber jumps pages;
progress % updates; open the outline TOC → **jump to a section (use a real
outlined PDF — exercises the destination-via-action fallback)**; **select
text → color bar → highlight**; tap the highlight → note editor; annotations
list shows it → tap → navigates back; quit + relaunch → **position restored
to a non-zero page** + highlights restored. Import a **CBZ** → pages render;
swipe/arrow through them (**memory stays flat on a 200+ MB comic — also
validates the async-extraction fix; first open should not freeze the UI**);
**comic reopens restored to a non-zero saved page** (SwiftUI `scrollPosition`
initial-value behavior); bookmark a page, toggle off; quit + relaunch → page
+ bookmark restored. Confirm a comic shows **no** Find/Appearance/highlight
chrome (capability-gated).

**NAMED RISK from the final review — macOS PDF selection-bar coordinates:**
`PDFNavigator` emits `SelectionInfo.rect` via `pdfView.convert(_:from:page)`
(AppKit view coordinates) and `ReaderScreen` positions the color bar treating
`rect.y` as a top-origin offset (`y = sel.rect.y - 52`), an assumption
inherited from the top-origin web-view path. If macOS `PDFView` reports
**bottom-origin** coordinates, the bar appears vertically mirrored. **Check:
select text in a PDF on macOS and confirm the color bar appears ABOVE the
selection** — if it's mirrored, flip the y-origin (one line) in
`ReaderScreen`'s PDF selection-bar placement.

## Smoke-test finding (2026-07-16): WKWebView needs the network-client entitlement

The first human smoke test found the reader rendered nothing in the sandboxed
app (console spammed `RBSAssertionErrorDomain … "WebProcess … does not exist"`).
Root cause: a sandboxed macOS app using WKWebView must carry
`com.apple.security.network.client` or the WebContent process can't launch —
even for purely local custom-scheme content. Fixed by adding
`ENABLE_OUTGOING_NETWORK_CONNECTIONS: YES` to `App/project.yml`. **The package
tests can never catch this** — `swift test` runs unsandboxed. Guard idea (no CI
yet): a build-time check that greps the built `iqra.app`'s
`codesign -d --entitlements` for `network.client`, run as part of any release
step. macOS reader launch + render is now human-confirmed.

## Manual smoke test — M3 reader path CONFIRMED (2026-07-16, macOS)

Human-confirmed working after the network-client entitlement fix: EPUB opens
and renders paginated; select → color bar → highlight; note editor
(add/change-color/delete); bookmarks; tap-to-edit an existing highlight; and
highlights/notes/bookmarks all **restore on reopen**. Still unconfirmed by a
human (not blocking): in-book search end-to-end, the iOS build in a simulator,
and large/image-heavy-EPUB memory/perf.

## Manual smoke test — original M1/M2 items still owed

On macOS + iOS: open an EPUB → select text → color bar → pick a color →
highlight drawn → tap it → note editor → add note / change color / Done →
annotations list shows the note glyph → tap it → navigates back → **turn
several pages and back → the highlight is still drawn** (this create-overlay
redraw path is now unit-tested but never visually confirmed) → bookmark a
page, toggle off → Find in Book → results stream → tap one → navigates →
quit + relaunch → highlights/notes/bookmarks all restored.

## Test-only deferrals (fold into the M5 gauntlet corpus)

- Sniffer: zip with wrong mimetype content, corrupt PK zip, 0-byte file.
- Namespaced container.xml / encryption.xml fixtures (parsers currently
  fail closed without `shouldProcessNamespaces`).
- PDF: empty-string info-dict values; zero-page valid PDF.
- ThumbnailPipeline: per-size failure on valid source returns `.written`
  silently (consider a `.partial` result).
- makeTitleSort: doubled internal whitespace, lowercase articles.
- authorSort tie-breaking; group_concat `ORDER BY` aggregate once the SQLite
  floor reaches 3.44.

## Manual smoke test still owed (plan Task 12, Step 5)

On macOS: launch, import an EPUB and a PDF (covers/titles appear), search by
author prefix, re-import the same EPUB (no duplicate), import two books
sharing an ISBN (conflict prompt appears — try both buttons; with 2+
conflicts queued, verify the second prompt re-presents), quit + relaunch
(library persists).
