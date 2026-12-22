# Loupe

A fast, local-first macOS screenshot and image triage app built with SwiftUI and Apple's built-in Vision & NaturalLanguage frameworks. Zero third-party dependencies, zero cloud calls.

Pick a folder of screenshots, actually *see* them in a large-thumbnail grid or full-bleed loupe view, separate important receipts and payment statements from throwaway chat-context screenshots, scrub PII locally with EXIF stripping, and trash or file everything in seconds.

## Features

- **Single-photo Action Queue (default)** — auto-selects one full-size image at a time with progress tracking, numbered filing actions (`1`–`9`), custom destination folders (`Actions…`), permanent **Skip** (`Space`), **Trash** (`⌫`), **Scrub PII** (`S`), and instant auto-advance.
- **Persistent permanent Skip** — skipped photos stay out of your queue across launches (`~/Library/Application Support/Loupe/skipped.json`), with a **Skipped** view to revisit, un-skip, or reset anytime.
- **Large-thumbnail Grid + Split Preview** — smooth `ImageIO` thumbnail caching, slider up to `960pt` (full-width 1-column feed at `≥760`), below-image badges, multi-select (`⌘`-click, `Shift`-click), and drag-and-drop folders.
- **100% offline OCR & auto-classification** — Apple Vision extracts text locally and buckets images into **Receipt**, **Statement**, **UI / Chat**, **Document**, or **Image**, with a live PII badge.
- **Search filenames and OCR text** — instant filtering across what's actually *inside* your screenshots.
- **Built-in PII scrubber** — side-by-side Before/After preview powered by Vision + `NLTagger` + regex rules (`EMAIL`, `PHONE`, `SSN`, `LONG_NUMBER`, `HASH_ID`, `IP_ADDRESS`, `STREET_ADDRESS`, `PERSON`, `PLACE`, optional dates/orgs/URLs). Scrub, file, and trash the raw original in a single step, stripping all EXIF/GPS/XMP/IPTC metadata.
- **Safe triage + Undo** — recoverable macOS Trash, collision-free filing into `Receipts/`, `Statements/`, `Keep/`, or your own custom folders, and `⌘Z` Undo (including un-skipping).
- **Persistent local scan cache** — stored at `~/Library/Application Support/Loupe/scan-cache.json` keyed by file path, size, and modified time.

## Keyboard Shortcuts

- **Global / Grid:** `⌘O` Add folder · `⌥Space` Toggle Queue/Grid · `⌘1`/`⌘2`/`⌘3` File · `⇧⌘S` Scrub PII · `⇧⌘K` Skip permanently · `⇧⌘F` Reveal in Finder · `⌘⌫` Move to Trash · `⌘Z` Undo · `⇧⌘R` Rescan
- **Inside Action Queue:** `1`–`9` File actions (built-in + custom) · `S` Scrub PII · `Space` Skip permanently · `⌫` Trash · `←` / `→` Browse · `O` Reveal in Finder · `G` Grid view · `⌘Z` Undo

## Build & Release

Built via GitHub Actions on `macos-26` into a downloadable `.dmg` + `.sha256` release asset:
- **CI (`.github/workflows/ci.yaml`):** runs `swift test` and `swift build -c release` on push/PR.
- **Release (`.github/workflows/release.yaml`):** manual `workflow_dispatch` that bumps version (optional `skip_bump` for `v0.1.0`), builds `Loupe.app`, packages `loupe-<version>.dmg`, pushes tag, and publishes a GitHub Release.

Local build (no npm/pip/brew required):

```bash
chmod +x scripts/*.sh
swift test
./scripts/build.sh
./scripts/create-dmg.sh
```

## Install (ad-hoc signed DMG)

```bash
hdiutil attach "loupe-<version>.dmg" -nobrowse -quiet
cp -R "/Volumes/Loupe/Loupe.app" /Applications/
xattr -cr /Applications/Loupe.app
open /Applications/Loupe.app
hdiutil detach "/Volumes/Loupe" -quiet
```

## Privacy Note

OCR can miss blurry, stylized, or handwritten text, as well as faces, signatures, and QR/barcodes. Always visually inspect scrubbed images before uploading them anywhere.
