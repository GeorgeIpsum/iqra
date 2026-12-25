# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

iqra is a native universal macOS/iOS/iPadOS ebook reader + library app
(Swift/SwiftUI), targeting rough feature parity with Apple Books. The
original Electron scaffold was abandoned; the project restarted 2026-07-11.

## Architecture

The validated architecture design lives at
`docs/superpowers/specs/2026-07-11-iqra-architecture-design.md` — read it
before making structural decisions. Key locked decisions:

- SwiftUI multiplatform app over three local Swift packages: IqraCore
  (shared models/protocols), IqraLibrary (GRDB catalogue + import
  pipeline), IqraReader (navigators conform to a base `Navigator`
  protocol plus capability protocols — `TextSelectable`,
  `RangeAnnotatable`, `Searchable`, `AppearanceConfigurable` — with the
  UI gating chrome by conformance check. EPUB via foliate-js in
  WKWebView, vendored at pin `78914ae`, supports highlights in 5
  Books-style colors, sticky notes, bookmarks, and in-book full-text
  search; MOBI/AZW3 (MOBI 6 and KF8) open in the same reflowable reader
  with the EPUB capabilities, via foliate's `mobi.js` + `fflate.js`
  vendored at the same pin, with metadata and cover read natively at
  import (PalmDB/MOBI/EXTH) and DRM-protected files quarantined; PDF via
  PDFKit ships read/spread/TOC/search/text-highlights+notes/bookmarks;
  CBZ comics ship a paged image viewer with position and bookmarks. CBR
  remains pending, and library-wide content search (FTS) is not built for
  any format). Annotations persist
  in the `annotation` table via `AnnotationStore` (range-CFI anchoring
  with text-context fallback, apply-seq versioning, tombstone deletes).
- Settings (`AppSettings`) are app-wide, shared by the Settings screen and
  the reader's Appearance popover; import asks about a duplicate when books
  share an ISBN, or also a UUID if the user chooses that.
- GRDB/SQLite persistence, records shaped for CloudKit (CKSyncEngine
  later); managed copy-on-import library folder; DRM-free formats only
- Adversarial design-review transcripts are in `.lil-bro/` (gitignored)

## Commands

- `swift test` — run all package tests (IqraCore, IqraLibrary, IqraReader); this is the primary gate
- `swift test --filter <TestClassName>` — run one test class
- `cd App && xcodegen generate` — regenerate the Xcode project (project.yml is the source of truth; iqra.xcodeproj is gitignored)
- `xcodebuild -project App/iqra.xcodeproj -scheme iqra -destination 'platform=macOS' build` — build the app
