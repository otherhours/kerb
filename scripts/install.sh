#!/usr/bin/env bash
set -euo pipefail

REPO="otherhours/kerb"
APP_NAME="Kerb"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
OPEN_APP=1
REQUESTED_VERSION="${KERB_VERSION:-}"

usage() {
  cat <<'EOF'
Install Kerb from GitHub Releases without attaching macOS browser quarantine.

Usage:
  install.sh [version] [options]

Options:
  --version <ver>   Install a specific release (e.g. 0.1.4 or v0.1.4)
  --dir <path>      Target directory for Kerb.app (default: /Applications)
  --no-open         Do not launch Kerb after installing
  -h, --help        Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      [[ $# -ge 2 ]] || { echo "error: --version requires a value" >&2; exit 1; }
      REQUESTED_VERSION="$2"
      shift 2
      ;;
    --dir)
      [[ $# -ge 2 ]] || { echo "error: --dir requires a value" >&2; exit 1; }
      INSTALL_DIR="$2"
      shift 2
      ;;
    --no-open)
      OPEN_APP=0
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [[ -z "$REQUESTED_VERSION" ]]; then
        REQUESTED_VERSION="$1"
        shift
      else
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
      fi
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: Kerb only runs on macOS." >&2
  exit 1
fi

MACOS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
if [[ "${SKIP_OS_CHECK:-0}" != "1" && "$MACOS_MAJOR" -lt 26 ]]; then
  echo "error: Kerb requires macOS 26.0 or newer (detected $(sw_vers -productVersion))." >&2
  exit 1
fi

if [[ -n "$REQUESTED_VERSION" ]]; then
  VERSION="${REQUESTED_VERSION#v}"
  TAG="v${VERSION}"
else
  LATEST_URL="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/${REPO}/releases/latest")"
  if [[ "$LATEST_URL" != *"/releases/tag/v"* ]]; then
    echo "error: could not resolve latest release tag from ${LATEST_URL}" >&2
    exit 1
  fi
  TAG="${LATEST_URL##*/}"
  VERSION="${TAG#v}"
fi

DMG_NAME="kerb-${VERSION}.dmg"
SHA_NAME="${DMG_NAME}.sha256"
BASE_URL="https://github.com/${REPO}/releases/download/${TAG}"

TMP_DIR="$(mktemp -d)"
MOUNT_DIR="$(mktemp -d)"
MOUNTED=0

cleanup() {
  if [[ "$MOUNTED" -eq 1 ]]; then
    hdiutil detach "$MOUNT_DIR" -quiet >/dev/null 2>&1 || true
  fi
  rm -rf "$MOUNT_DIR" "$TMP_DIR"
}
trap cleanup EXIT

echo "Downloading ${DMG_NAME} (${TAG})..."
curl -fL --progress-bar -o "${TMP_DIR}/${DMG_NAME}" "${BASE_URL}/${DMG_NAME}"
curl -fsSL -o "${TMP_DIR}/${SHA_NAME}" "${BASE_URL}/${SHA_NAME}"

echo "Verifying SHA-256 checksum..."
(cd "$TMP_DIR" && shasum -a 256 -c "$SHA_NAME")

echo "Mounting ${DMG_NAME}..."
hdiutil attach "${TMP_DIR}/${DMG_NAME}" -mountpoint "$MOUNT_DIR" -nobrowse -quiet
MOUNTED=1

SRC_APP="${MOUNT_DIR}/${APP_NAME}.app"
if [[ ! -d "$SRC_APP" ]]; then
  echo "error: ${APP_NAME}.app not found in ${DMG_NAME}" >&2
  exit 1
fi

mkdir -p "$INSTALL_DIR"
DST_APP="${INSTALL_DIR}/${APP_NAME}.app"

if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
  echo "warning: ${APP_NAME} is currently running; quit and reopen it after installation to use ${TAG}." >&2
fi

echo "Installing to ${DST_APP}..."
rm -rf "$DST_APP"
ditto "$SRC_APP" "$DST_APP"

# curl does not add com.apple.quarantine, but clear it defensively if present.
xattr -dr com.apple.quarantine "$DST_APP" >/dev/null 2>&1 || true

hdiutil detach "$MOUNT_DIR" -quiet
MOUNTED=0

echo "Installed ${APP_NAME} ${TAG} to ${DST_APP}"

if [[ "$OPEN_APP" -eq 1 ]]; then
  open "$DST_APP"
fi
