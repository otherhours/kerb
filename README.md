<p align="center">
  <img src="Resources/app-icon-256.png" width="128" height="128" alt="Kerb app icon" />
</p>

<h1 align="center">Kerb</h1>

A fast, local-first macOS screenshot and image triage app built with SwiftUI and Apple's built-in Vision & NaturalLanguage frameworks. Zero third-party dependencies, zero cloud calls.

Pick a folder of screenshots, actually *see* them in a large-thumbnail grid or single-photo action queue, separate important receipts and payment statements from throwaway chat-context screenshots, scrub PII locally with EXIF stripping, and trash or file everything in seconds.

## Features

- **Single-photo Action Queue (default)** — auto-selects one full-size image at a time with progress tracking, instant auto-advance, and four simple outcomes: **`Keep`** (`K` → moves into `Keep/`), **`Skip`** (`Space` → permanently hidden from the queue), **`Trash`** (`⌫`), plus an optional **`Move to…`** menu for one-off subfolders.
- **Standalone side actions:**
  - **Scrub PII (`S`)** — side-by-side Before/After preview powered by Vision + `NLTagger` + regex rules (`EMAIL`, `PHONE`, `SSN`, `CREDIT_CARD` via Luhn, labeled `ACCOUNT_NUMBER`, `IP_ADDRESS`, `STREET_ADDRESS`, `PERSON`, `PLACE`, optional order/confirmation codes, dates, orgs, URLs). Save a copy, replace in place, or **`Save to Keep & Trash Original`** in one click — strips all EXIF/GPS/XMP/IPTC metadata.
  - **OCR Smart Rename** — editable `Suggested Name (OCR)` field in the inspector (`date + vendor/subject + bucket/amount`), completely separate from `Keep` and undoable with `⌘Z`.
- **Persistent permanent Skip** — skipped photos stay out of your queue across launches (`~/Library/Application Support/Kerb/skipped.json`), with a **Skipped** view to revisit, un-skip, or reset anytime.
- **Large-thumbnail Grid + Split Preview** — smooth `ImageIO` thumbnail caching, slider up to `960pt` (full-width 1-column feed at `≥760`), below-image badges, multi-select (`⌘`-click, `Shift`-click), and drag-and-drop folders.
- **100% offline OCR & smart viewing filters** — Apple Vision extracts text locally so you can filter by **Receipts & Statements**, **UI / Chat**, **Contains PII**, **Documents**, or search filenames and OCR text.
- **Safe triage + Undo** — recoverable macOS Trash, collision-free moves, and `⌘Z` Undo (including un-skipping and renames).
- **Persistent local scan cache** — stored at `~/Library/Application Support/Kerb/scan-cache.json` keyed by file path, size, and modified time.

## Keyboard Shortcuts

- **Global / Grid:** `⌘O` Add folder · `⌥Space` Toggle Queue/Grid · `⌘K` Keep · `⇧⌘K` Skip permanently · `⇧⌘S` Scrub PII · `⇧⌘F` Reveal in Finder · `⌘⌫` Move to Trash · `⌘Z` Undo · `⇧⌘R` Rescan
- **Inside Action Queue:** `K` Keep · `Space` Skip permanently · `⌫` Trash · `S` Scrub PII · `O` Reveal in Finder · `←` / `→` Browse · `G` Grid view · `⌘Z` Undo

## Build & Release

Built via GitHub Actions on `macos-26` into a downloadable `.dmg` + `.sha256` release asset:
- **CI (`.github/workflows/ci.yaml`):** runs `swift test` and `swift build -c release` on push/PR.
- **Release (`.github/workflows/release.yaml`):** manual `workflow_dispatch` that bumps version (optional `skip_bump` for `v0.1.0`), builds `Kerb.app`, packages `kerb-<version>.dmg`, pushes tag, and publishes a GitHub Release.

Local build (no npm/pip/brew required):

```bash
chmod +x scripts/*.sh
swift test
./scripts/build.sh
./scripts/create-dmg.sh
```

## Install

### Homebrew (recommended for updates)

```bash
brew tap otherhours/tap
brew install --cask otherhours/tap/kerb
```

Check for and install updates:

```bash
brew update && brew outdated --cask kerb
brew upgrade --cask kerb
```

Updates stay outside the app — there is no in-app updater or background daemon.

### Manual DMG (ad-hoc signed)

```bash
hdiutil attach "kerb-<version>.dmg" -nobrowse -quiet
cp -R "/Volumes/Kerb/Kerb.app" /Applications/
xattr -cr /Applications/Kerb.app
open /Applications/Kerb.app
hdiutil detach "/Volumes/Kerb" -quiet
```

## Privacy Note

OCR can miss blurry, stylized, or handwritten text, as well as faces, signatures, and QR/barcodes. Always visually inspect scrubbed images before uploading them anywhere.

Kerb never phones home to GitHub for update checks or telemetry. Updates come strictly via Homebrew (`otherhours/tap`) or GitHub Releases.
