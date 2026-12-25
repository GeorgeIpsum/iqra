# M6, part 1 — Settings and Import Matching: Design

Date: 2026-12-25. Parent spec:
`docs/superpowers/specs/2026-07-11-iqra-architecture-design.md` ("Build
order", M6). M6 is split into three parts, each with its own design and plan:

1. **Settings and import matching** (this document)
2. Library: sidebar, Reading Now, collections, removing a book
3. Reader extras: annotation export, dictionary lookup, stats

## Intent

Make iqra pleasant enough to be an everyday reader before sync arrives. This
part gives the app its first settings screen, makes duplicate detection work
across formats, and removes the rough edges found in the M5 smoke pass.

## Goals

- One settings screen, on the Mac and on iPhone/iPad, for reading appearance,
  PDF pages and duplicate matching.
- An EPUB and a Kindle file of the same book are recognised as the same book
  whenever both carry its ISBN as an identifier, however each file writes it.
- The user chooses whether UUIDs also count as a match.
- Opening a slow book shows that something is happening, in the theme's own
  colours.
- Library tiles and import problems read cleanly.

## Non-goals

- Appearance per book (approach B below).
- A font picker. `ReaderSettings.fontFamily` stays without a control.
- Matching on title and author.
- Merging books already in the library as duplicates.
- Fixed-layout Kindle books (`famouspaintings`).
- Recolouring PDF pages in dark themes.
- **AZW3 cover selection.** It was on the list because Alice shows an interior
  illustration, on the theory that EXTH 129 would name the right image. The
  Alice files have no cover record of any kind (no EXTH 129, 201 or 202), and
  in every other sample 129 names the same image as the 201 we already read.
  There is nothing to fix; the first image stays the fallback.
- Retrying or resolving items from the "Not Imported" list.

## Anti-goals

- A settings change must never move the reading position or lose a highlight.
- An update must not reset appearance settings already saved.
- Nothing is attached to an existing book without the user's answer.

## Approaches

The question was how the settings screen relates to the Appearance popover.

- **A. One set of values, two places to change it. Chosen by the owner.**
  Settings holds everything; the popover stays as the quick way to change
  theme and text while reading. No per-book looks.
- **B. Settings holds defaults, the popover changes only the open book.** Needs
  per-book storage, a reset control, and later sync. Can be added on top of A.
- **C. Settings holds only matching and PDF pages.** Least work, but the theme
  can only be changed from inside a book.

## Settings screen

- **Mac:** the standard Settings window (⌘,), with two tabs, Reading and
  Importing.
- **iPhone/iPad:** a gear button in the library toolbar opens a sheet with the
  same two sections.

```
Reading
  Theme          Match system / Light / Sepia / Grey / Dark / Black
  Text size      70–200 %, step 10
  Line height    1.0–2.2, step 0.1
  Justify text   on/off
  Layout         Pages / Scroll
  Two-page PDFs  on/off (off by default)

Importing
  Ask about duplicates when books share:
     an ISBN (default)  /  an ISBN or a UUID
```

- The Appearance popover shows the same controls as the Reading section,
  except the PDF toggle. In a PDF it shows only the controls that do something
  there: theme and two-page.
- One shared, observable settings object in the app owns the values. A change
  in either place appears in the other and in the open book immediately.
- Values persist in `UserDefaults`, as today.
- Settings saved by the current version carry over, including the theme.
  Settings saved by this version must still load after a later version adds a
  field: a missing field takes its default instead of discarding the rest.

## Themes

| Theme | Background | Text |
|---|---|---|
| Light | `#ffffff` | `#1a1a1a` (unchanged) |
| Sepia | `#f4ecd8` | `#5b4636` (unchanged) |
| Grey  | `#3a3a3c` | `#e0e0e0` |
| Dark  | `#121212` | `#d6d6d6` (unchanged) |
| Black | `#000000` | `#c8c8c8` |

- **Match system** uses Light or Dark and follows the system while a book is
  open. It is the default for a fresh install; an existing saved theme is kept.
- Grey and Black count as dark, so the existing override of a book's own
  colours applies to them.
- A PDF opens with the theme's background around its pages. Today the theme is
  ignored until a setting is changed.

## Two-page PDFs

- When on, a PDF shows two pages side by side while the reading area is wider
  than it is tall, and one page otherwise. It follows window resizing and
  rotation.
- The first page stands alone, as a cover does, so later spreads pair as in a
  printed book.
- Previous and Next move by a whole spread. Switching the setting, resizing or
  reopening keeps the current page on screen.
- The saved position is the exact page the reader was on, and it stays that
  page through spread changes until they turn the page. Someone on a right-hand
  page who turns two-page on and off again is still on that page.
- While a spread is showing, a bookmark on either page counts as "bookmarked",
  and the button removes it instead of adding a second one. The percentage
  counts the later visible page, so a book ending on a spread reaches 100 %.

## Duplicate matching

**One written form per identifier**, produced by one shared function in
IqraCore and used by every extractor:

- **ISBN:** 13 digits, no spaces or hyphens. A valid ISBN-10 is converted to
  its ISBN-13. The checksum must be right.
- A value counts as an ISBN when it is labelled as one (EPUB `opf:scheme`,
  `urn:isbn:` or `isbn:` prefix, MOBI EXTH 104, or MOBI EXTH 112 with one of
  those prefixes), or when an unlabelled value is
  a valid 13-digit number starting 978 or 979. An unlabelled 10-digit number is
  never taken for an ISBN: one random number in eleven would pass.
- For EPUBs only `dc:identifier` is read. `dc:source` often names the print
  edition an ebook was made from, which is a different book to match on.
- **UUID:** lower case, without `urn:uuid:` or `calibre:`.
- **Anything else** is kept as type `other` with its text as written, and never
  matches. Today the EPUB extractor files all of these, including unlabelled
  ISBNs, as `uuid`.

**The rule** is a value passed to the import call: ISBN only (default), or ISBN
or UUID. It applies to imports from then on. A match always asks; the
exact-same-file check is unaffected.

**Books already in the library** get their stored identifiers rewritten to the
new form once, by a database migration that also removes repeats within one
book. No books are merged. `metadata.json` files are left alone; identifiers
are put in the new form whenever a book is inserted, so one re-adopted from an
old `metadata.json` ends up the same.

**The prompt** names both sides: "“Sway.azw3” looks like another copy of
“Sway”, which is already in your library." Buttons are unchanged.

## Rough edges

- **Loading.** Opening a book shows a spinner on the theme's background until
  the first page is in place, which also hides the white flash. A jump
  (Contents, annotation, search result) that takes longer than about a third of
  a second shows a spinner over the page. Every open ends in a page or an error:
  a failure, including a comic with no images, removes the spinner and says so.
- **Covers.** Tiles show the whole cover, scaled to fit 140 × 200 and aligned to
  the bottom, instead of cropping it. Nothing outside the tile is clickable.
- **Import problems.** "Not Imported" uses sentences instead of code names:

| State | Text |
|---|---|
| `drmProtected` | Protected by DRM, so iqra can't open it. |
| `unsupportedFormat` | iqra doesn't support this kind of file. |
| `corruptContainer` | The file is damaged or can't be read. |
| failed | The import didn't finish. Try importing it again. |
| pending | Waiting for your answer about a possible duplicate. Import it again to choose. |

- **Entries clear themselves.** When a file is imported again from the same
  path and the import succeeds (added, attached, or already in the library),
  earlier "Not Imported" entries for that path go away. When it fails or is
  cancelled again, the newest entry replaces the older ones. A file that was
  moved keeps its old entry.

## Constraints

- iOS 17 and macOS 14 remain the minimum versions.
- Vendored foliate-js files are not edited.
- IqraReader and IqraLibrary do not import each other.
- The app target has no tests, so logic that can go wrong lives in the
  packages: theme resolution, loading of saved settings, identifier
  forms, the matching rule, the migration, and the wording of import problems.

## Done when

- `swift test` passes, including tests for: every ISBN form above matching
  every other; an unlabelled ISBN; UUIDs matching only when chosen; `other`
  never matching; the migration on rows in today's form; old saved settings
  loading unchanged; settings with a missing field; each theme and Match
  system; a right-hand PDF page, and its bookmark, kept across the two-page
  switch; a re-import clearing its old entries; and a failing open reporting an
  error.
- The app builds for macOS and the iOS Simulator.
- A pass in the Mac app covers: a change in Settings showing in an open book and
  in the popover; two-page PDF; the wide `famouspaintings` cover; and an EPUB
  and a Kindle file sharing an ISBN raising the prompt.

## Left to the builder

File layout, type names, how the spinner is wired to the reader, and the order
of work.
