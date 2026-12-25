# M5 — MOBI / AZW3 Support: Design

Date: 2026-12-25. Parent spec:
`docs/superpowers/specs/2026-07-11-iqra-architecture-design.md` (sections
"The reflowable-text engine", "Import pipeline", "Build order"). Where this
document and the parent spec disagree, this document records a deliberate
narrowing for M5 and says so.

## Intent

A Kindle-format library becomes fully usable in iqra at the same level as
EPUB. A DRM-free `.mobi` or `.azw3` file imports like any other book (title,
author, cover, dedupe), opens in the same reader as EPUB, and supports
everything the EPUB reader supports: pagination and scroll, appearance
settings, table of contents, highlights in five colours, notes, bookmarks,
in-book search, and position restore. DRM-protected Kindle files never reach
the reader; they land in quarantine with a clear reason.

## Goals

- Import MOBI 6 (`.mobi`, `.prc`, `.azw`) and KF8 (`.azw3`) files, including
  combined files that carry both, through the existing import pipeline with
  natively extracted metadata and cover.
- Quarantine DRM-protected files as `drmProtected` and unopenable variants as
  `unsupportedFormat`, at import, before any copy into the managed library.
- Open imported MOBI/KF8 books in `EPUBNavigator` via foliate-js's own MOBI
  parser, with every `EPUBNavigator` capability working unchanged.
- Annotations and reading position made on a MOBI book survive quit and
  relaunch.

## Non-goals

- **Library-wide search inside book text.** The parent spec lists "lazy FTS"
  under M5. Decided 2026-12-25: left out. No `content_fts` index exists for
  any format yet; it becomes its own milestone covering every format at once.
  M5 adds no FTS tables, queues, or text extraction.
- **CBR.** Stays quarantined; not part of M5.
- **Conversion** of MOBI to EPUB, on import or on open.
- **KFX, Topaz, and any Kindle format that is not a `BOOKMOBI` PalmDB.**
- **Removing or working around DRM**, in any form.
- **Writing metadata back** into MOBI files.

## Anti-goals

- The catalogue must not depend on the reader or any JavaScript to import a
  MOBI. Importing hundreds of files must not start a web view.
- The human-verified EPUB loading path must not change behaviour. MOBI is an
  added path beside it, not a replacement for it.
- A DRM-protected or malformed file must never produce a half-working reader
  showing garbage text. It quarantines at import, and if one reaches the
  reader anyway the reader fails with an error, not a blank or scrambled page.
- No edits to vendored foliate-js files. New vendored files are byte-identical
  to the pinned commit.

## Constraints

- foliate-js is vendored at `johnfactotum/foliate-js@78914ae`
  (`Sources/IqraReader/Vendor/foliate-js/PINNED.txt`). The vendored copy
  currently lacks `mobi.js` and `vendor/fflate.js`; `view.js` references both.
- Package boundaries: IqraReader never imports IqraLibrary; IqraLibrary never
  imports IqraReader. The app is the composition point.
- `FormatType` already has `.mobi`; `FormatSniffer` already recognises
  `BOOKMOBI` at offset 60; `NavigatorFactory` already routes `.mobi` to
  `EPUBNavigator`. The managed copy is stored as `<formatID>.mobi` whatever
  the source extension was (`.azw3`, `.azw`, `.prc`); `originalFileName`
  keeps the original.
- `ImportRejection` has exactly `drmProtected`, `unsupportedFormat`,
  `corruptContainer`. M5 adds no new cases.
- Sandboxed app: the reader's web content is served only through the custom
  scheme handler, with the existing content-blocking rule list.
- No Kindle or calibre tooling is assumed on a developer machine.

## Approaches considered

1. **Native metadata parser + foliate's MOBI parser behind a second bridge
   loading path (chosen).** Import reads the PalmDB/MOBI/EXTH headers in
   Swift. The reader hands the file to foliate's `MOBI` class; EPUB keeps
   today's zip.js path. Matches the parent spec, touches no verified EPUB
   code, and every reader feature after loading is shared.
2. **Convert MOBI to EPUB on import or on open.** Rejected by the parent
   spec ("no convert-on-import pipeline"). It adds a converter that must be
   trusted with every book and duplicates what foliate already does.
3. **Replace our EPUB loader with foliate's own `view.open(file)` format
   sniffing for all formats.** Less bridge code, but it rewrites the one
   loading path that has been human-verified (zip.js configuration, SHA-1
   for font deobfuscation) for no benefit to MOBI.
4. **Extract metadata through the reader engine** (`MOBI.getMetadata()` in
   JavaScript). Rejected: the parent spec forbids the catalogue depending on
   the web view, and it would make bulk import slow.

Picked 1, confirmed by the user 2026-12-25.

## Design

### 1. Import: `MOBIMetadataExtractor` (IqraLibrary)

A new `MOBIMetadataExtractor.extract(fileURL:) -> ExtractionResult`, routed
from `ImportPipeline.extractMetadata` for `.mobi`, and the sniff guard in
`importFile` widened to admit `.mobi`. It reads only what it needs, never
the book text:

- **PalmDB header**: record count and the record offset table.
- **Record 0**: PalmDOC header (compression, encryption), MOBI header
  (header length, text encoding 1252 or 65001, MOBI version, full-name
  offset and length, first-image index, EXTH flag), then EXTH records if
  flagged.
- **Combined files**: EXTH 121 in the first (MOBI 6) header gives the KF8
  boundary record. When present and valid, mirror what foliate's
  `MOBI.open` does, exactly, so the library and the reader agree:
  - EXTH metadata (title, authors, cover offset and the rest) comes from
    the **KF8** header at the boundary record.
  - The **first-image index** used to locate the cover comes from the
    **first (MOBI 6)** header, and cover records are absolute record
    numbers in the file, not relative to the boundary.
  - **Encryption** is checked on both headers; non-zero in either rejects.
  - **Compression** is validated on both headers.
  - If the KF8 header is unreadable, fall back to the MOBI 6 header alone.

Classification, in this order:

| Condition | Result |
|---|---|
| Truncated or inconsistent PalmDB / missing `MOBI` magic in record 0 / offsets outside the file | `.rejected(.corruptContainer)` |
| PalmDOC encryption field is non-zero (1 = old Mobipocket, 2 = Kindle) | `.rejected(.drmProtected)` |
| Compression is not 1 (none), 2 (PalmDOC) or 17480 (HUFF/CDIC) | `.rejected(.unsupportedFormat)` |
| MOBI version 8 (KF8) with no EXTH block (foliate's KF8 reader throws on it) | `.rejected(.unsupportedFormat)` |
| Otherwise | `.extracted(metadata, coverData:)` |

Metadata mapping into `ExtractedMetadata`:

- **Title**: EXTH 503 (updated title) if present, else the MOBI full-name
  field, else the PalmDB name, else the file name without extension.
  `titleSort` via the existing `makeTitleSort`.
- **Contributors**: each EXTH 100 is an author, in file order, using the
  same role and sort conventions as the EPUB extractor.
- **Publisher** EXTH 101, **description** EXTH 103, **language** from EXTH
  524 if present, else the MOBI header locale code mapped to a BCP-47
  primary tag, else nil.
- **Text clean-up** (my call): title, authors, publisher and description
  have HTML character entities decoded (`&amp;` → `&`), as foliate does for
  the same fields, so the library grid and the reader show the same title.
  Markup inside a description is otherwise stored as-is and trimmed — the
  EPUB extractor does not strip HTML from descriptions either, and M5 does
  not change EPUB import output.
- **Identifiers**: the existing vocabulary has two types, `"isbn"` and
  `"uuid"` (`OPFParser`), and the dedupe ladder's identifier rung ignores
  `"uuid"`. M5 keeps both facts: EXTH 104 becomes an `"isbn"` identifier
  when it validates as an ISBN; a `urn:isbn:` value in EXTH 112 likewise;
  a UUID found in EXTH 112 or 113 (`urn:uuid:…`, `calibre:<uuid>`) becomes
  `"uuid"`. Anything else (a bare ASIN, free text) is dropped, not invented
  into a new type. Consequence, decided by the owner 2026-12-25: matching
  stays ISBN-only, so two editions of one book are offered for attachment
  only when both carry the same ISBN; otherwise they import as two books.
  A user-selectable matching rule is a possible later feature, not M5.
- **Cover**: EXTH 201 (cover offset) added to the first-image index gives
  the cover record; if absent or not an image, EXTH 202 (thumbnail offset);
  if neither, the first record at or after the first-image index whose bytes
  sniff as JPEG, PNG or GIF. No cover is a valid result (`coverData: nil`).
- Strings decode with the header's encoding; invalid bytes are replaced, not
  fatal.

Every read is bounds-checked against the file size. EXTH record lengths and
counts are untrusted: a length under 8, or one that runs past record 0, ends
EXTH parsing with what was read so far. A cover record over a sane cap
(builder's call; the thumbnail pipeline already downsamples) is skipped.

### 2. Reader: vendoring

Add `mobi.js` and `vendor/fflate.js` from `78914ae`, byte-identical, under
`Sources/IqraReader/Vendor/foliate-js/`. Record both in `PINNED.txt` with
their SHA-256 so a future re-vendor can be verified:

- `mobi.js` — `016526df13a9f11ee6671a8c74346e1cf41fe6bdfe50165fdcbf744f015694f3`
- `vendor/fflate.js` — `e63bcc21f83a43e5f71d5cbefd351ff4d4dbd57bef8b29ad65c8bd65752f6e6b`

(Fetched from the pinned commit on 2026-12-25. `mobi.js` has no imports of
its own.) The scheme handler already serves anything under
`vendor/foliate-js/`; confirm the two new files are reachable and that no
other path is opened up.

### 3. Reader: loading path

- **Scheme handler.** The book bytes are served today at `book.epub` with an
  EPUB MIME type. Add a format-neutral route (`book`) that serves the same
  memory-mapped file with `application/octet-stream`, and keep `book.epub`
  working exactly as now. The handler does not need to know the format.
- **Start config.** `EPUBNavigator` passes the format to the bridge in the
  existing `iqra.start(config)` call (`format: "epub" | "mobi"`).
  `NavigatorFactory` supplies it. The navigator keeps its name and its
  `bookFileURL` parameter; renaming the class is out of scope.
- **Bridge.** `iqra.start` branches on `config.format`:
  - `epub`: today's code, unchanged.
  - `mobi`: fetch the book as a blob, confirm with foliate's `isMOBI`, then
    `new MOBI({ unzlib }).open(blob)` and `view.open(book)`. `mobi.js` and
    `fflate.js` are imported dynamically inside this branch so the EPUB path
    loads no extra code.
  - Before opening, the bridge reads the encryption field itself (two bytes
    in record 0, and in the KF8 boundary record's header for a combined
    file) and, if non-zero, posts the existing `error` message with a
    DRM-specific text. foliate's parser does not check it and would render
    scrambled text. This is defence in depth behind the import check.
- Everything after `view.open(book)` is shared: settings, relocation
  events, table of contents, annotations, search, selection.

### 4. Positions and annotations

foliate builds position strings (CFIs) for MOBI the same way it does for any
book whose sections carry no CFI of their own: a synthetic base from the
section index, joined with a range inside the section document
(`view.js` `getCFI`). Section splitting is derived from the file's own
structure, so the same file yields the same sections every time. The design
therefore reuses the EPUB anchoring unchanged: `Locator.cfi`, range-CFI
annotations with text-context fallback, `spineIndex` from the bridge.

This was established by reading `view.js` and `mobi.js`, not by running
them. **The first reader task must prove it, for both kinds**: open a book,
create a highlight, tear the navigator down, open the same file again, and
assert the highlight is redrawn at the same text. MOBI 6 and KF8 split
sections in entirely different ways (page-break markers versus skeleton and
fragment tables), so the gate runs on the synthetic MOBI 6 fixture and on a
KF8 file from the local corpus. That means the local corpus harness is built
before the first reader task. If either fails, stop and bring it back; the
fallback is text-context anchoring, which is a design change.

`spineHref` for MOBI sections: section ids are integers, and the navigator
reads `spineHref` as a string, so it is nil for MOBI locators. Nothing
outside `Locator` reads it; leave it nil.

### 5. Fixed-layout and odd files

- KF8 fixed-layout books (comics, children's books) are opened through the
  same path; foliate picks its fixed-layout renderer from the book's
  rendition data. Appearance settings that don't apply are ignored by the
  renderer, as with fixed-layout EPUB today. No extra UI in M5.
- HUFF/CDIC-compressed files are accepted (foliate decompresses them) but no
  sample is available; see Testing.
- A MOBI with no table of contents shows a disabled Contents button, as
  other formats do.

### 6. Library and quarantine surface

No new UI. A MOBI appears in the grid with its cover and title; a rejected
one appears in the existing quarantine list. That list shows the raw reason
name today (`drmProtected`, `unsupportedFormat`, `corruptContainer`) for
every format; wording it for people is library polish, not M5. The import
file picker's allowed types gain the Kindle extensions (`mobi`, `azw3`,
`azw`, `prc`) using extension-derived dynamic types, the way `.cbz` was
added. `openableFormat` must treat `.mobi` as openable.

## Testing

- **Synthetic fixtures, generated in test code.** A small Swift builder that
  writes a valid uncompressed MOBI 6 file (compression 1) with chosen EXTH
  records, cover record, encoding and encryption field. It covers: metadata
  mapping, every title fallback, cover fallbacks, CP-1252 and UTF-8, the DRM
  and unsupported-compression rejections, and the corrupt cases (truncated
  header, offsets past end of file, hostile EXTH lengths). The same builder
  feeds the reader tests (open, paginate, relocate, TOC, search,
  annotation round-trip across reopen).
- **A hostile-MOBI reader test**, mirroring the existing hostile-EPUB one:
  book HTML carrying a script, a remote image and a remote stylesheet must
  not execute or load.
- **Local corpus tests.** Eight real DRM-free files exist on the owner's
  machine in `~/Downloads/iqra-samples` (four books, each as MOBI 6 and
  KF8, all PalmDOC-compressed; one multilingual, one image-heavy, one with
  no EXTH cover record). Tests that import and open each of them read the
  folder from an environment variable and skip when it is unset or missing.
  They are the only automated KF8 coverage, because a KF8 file can't
  reasonably be synthesised in test code. They do not run in a clean
  checkout.
- **Not covered by any automated test**: combined MOBI 6 + KF8 files,
  HUFF/CDIC compression, real DRM-protected files (the encryption field is
  tested synthetically), fixed-layout KF8.
- **Manual smoke pass** on macOS at the end, as for M4: import the eight
  samples (covers and titles appear, a `.mobi` and `.azw3` of the same book
  behave sensibly under dedupe), open one of each kind, page, change
  appearance, jump via Contents, highlight, add a note, bookmark, search,
  quit and relaunch, confirm position and annotations restored.

## Left to the builder

- Internal shape of the parser (one type or several), the cover size cap,
  the locale-code table's extent, and file/test names.
- Exact text of the DRM error raised by the bridge.
- Whether the format-neutral book route replaces `book.epub` in the EPUB
  path later; in M5 both exist.
- How the local corpus folder is named in the environment.

## Open questions for the owner

Calls made on the owner's behalf, all reversible:

1. **No sample file is committed to the repository.** KF8 is tested only by
   the local corpus tests. Committing one small sample (for example the
   226 KB `Sway.azw3`) would give KF8 coverage in any checkout, if its
   licence allows redistribution.
