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

## Install (ad-hoc signed, macOS 26+)

Kerb builds are ad-hoc signed rather than Apple-notarized, so browser downloads trigger Gatekeeper (**Privacy & Security → Open Anyway**). Installing via `curl` avoids the browser quarantine flag and verifies the release SHA-256 checksum before copying `Kerb.app` to `/Applications`:

```bash
curl -fsSL https://raw.githubusercontent.com/otherhours/kerb/main/scripts/install.sh | bash
```

Optional flags: `curl -fsSL https://raw.githubusercontent.com/otherhours/kerb/main/scripts/install.sh | bash -s -- --no-open` (also supports `--dir "$HOME/Applications"` or a version pin like `v0.1.4`).

If you prefer to inspect and run the steps directly (or already downloaded the DMG in a browser):

```bash
DMG="kerb-<version>.dmg"
shasum -a 256 -c "${DMG}.sha256"
hdiutil attach "$DMG" -nobrowse -quiet
ditto "/Volumes/Kerb/Kerb.app" /Applications/Kerb.app
xattr -dr com.apple.quarantine /Applications/Kerb.app
hdiutil detach "/Volumes/Kerb" -quiet
open /Applications/Kerb.app
```

## Privacy Note

OCR can miss blurry, stylized, or handwritten text, as well as faces, signatures, and QR/barcodes. Always visually inspect scrubbed images before uploading them anywhere.
