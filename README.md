# Loupe

A fast, local-first macOS screenshot and image triage app built with SwiftUI and Apple's built-in Vision & NaturalLanguage frameworks. Zero third-party dependencies, zero cloud calls.

Pick a folder of screenshots, actually *see* them in a large-thumbnail grid or full-bleed loupe view, separate important receipts and payment statements from throwaway chat-context screenshots, scrub PII locally with EXIF stripping, and trash or file everything in seconds.

## Features

- **Large-thumbnail Grid & Loupe triage modes** — smooth `ImageIO` thumbnail caching, zoom slider, multi-select (`⌘`-click, `Shift`-click), and drag-and-drop folders.
- **100% offline OCR & auto-classification** — Apple Vision extracts text locally and buckets images into **Receipt**, **Statement**, **UI / Chat**, **Document**, or **Image**, with a live PII badge.
- **Search filenames and OCR text** — instant filtering across what's actually *inside* your screenshots.
- **Built-in PII scrubber** — side-by-side Before/After preview powered by Vision + `NLTagger` + regex rules (`EMAIL`, `PHONE`, `SSN`, `LONG_NUMBER`, `HASH_ID`, `IP_ADDRESS`, `STREET_ADDRESS`, `PERSON`, `PLACE`, optional dates/orgs/URLs). Re-scans the redacted output and strips all EXIF/GPS/XMP/IPTC metadata when saving a clean `.scrubbed.png`.
- **Safe triage + Undo** — recoverable macOS Trash, collision-free filing into `Receipts/`, `Statements/`, or `Keep/` (either inside each source folder or a chosen archive folder), and `⌘Z` Undo.
- **Persistent local scan cache** — stored at `~/Library/Application Support/Loupe/scan-cache.json` keyed by file path, size, and modified time.

## Keyboard Shortcuts

- **Global / Grid:** `⌘O` Add folder · `⌥Space` Toggle Grid/Loupe · `⌘1` Receipts · `⌘2` Statements · `⌘3` Keep · `⇧⌘S` Scrub PII · `⇧⌘F` Reveal in Finder · `⌘⌫` Move to Trash · `⌘Z` Undo · `⇧⌘R` Rescan
- **Inside Loupe view:** `←` / `→` Navigate · `R` Receipts · `T` Statements · `K` Keep · `S` Scrub PII · `O` Reveal in Finder · `⌫` Trash · `Space` Back to Grid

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
