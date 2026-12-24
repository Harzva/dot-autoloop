#!/bin/bash
set -euo pipefail

# Universal 1-line macOS installer for DotCrew.app (macOS 14+ Universal 2: arm64 + x86_64).
# Downloads the latest (or --tag <tag>) GitHub Release archive, verifies SHA-256, unpacks with
# ditto into /Applications/DotCrew.app, links ~/.local/bin/dotcrew, syncs SKILL.md, and runs --check.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/Harzva/dot-autoloop/main/plugins/dotcrew-app/scripts/install-macos.sh | bash
#   bash install-macos.sh [--tag dotcrew-v0.2.3] [--no-open] [--autostart]

REPO="Harzva/dot-autoloop"
TAG=""
OPEN_APP=1
ENABLE_AUTOSTART=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag)
      TAG="${2:-}"
      shift 2
      ;;
    --no-open)
      OPEN_APP=0
      shift
      ;;
    --autostart)
      ENABLE_AUTOSTART=1
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--tag dotcrew-vX.Y.Z] [--no-open] [--autostart]"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "DotCrew.app requires macOS 14.0+ (detected $(uname -s))." >&2
  exit 1
fi

macos_major=$(sw_vers -productVersion | awk -F. '{print $1}')
if [[ "${macos_major:-0}" -lt 14 ]]; then
  echo "DotCrew.app requires macOS 14.0+ (detected $(sw_vers -productVersion))." >&2
  exit 1
fi

if [[ -z "$TAG" ]]; then
  echo "[DotCrew] Resolving latest release tag from github.com/$REPO ..." >&2
  TAG=$(curl -fsSL "https://api.github.com/repos/$REPO/releases" \
    | python3 -c 'import json,sys; rels=json.load(sys.stdin); tags=[r["tag_name"] for r in rels if not r.get("draft") and r.get("tag_name","").startswith("dotcrew-v")]; print(tags[0] if tags else "")')
  if [[ -z "$TAG" ]]; then
    echo "Could not resolve a published dotcrew-v* release tag from github.com/$REPO." >&2
    exit 1
  fi
fi

ARCHIVE="DotCrew-${TAG}-macos.zip"
BASE_URL="https://github.com/$REPO/releases/download/${TAG}"
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/dotcrew-install.XXXXXXXX")
trap 'rm -rf -- "$STAGE"' EXIT

echo "[DotCrew] Downloading ${ARCHIVE} (${TAG}) ..." >&2
curl -fL --progress-bar "${BASE_URL}/${ARCHIVE}" -o "${STAGE}/${ARCHIVE}"
curl -fsSL "${BASE_URL}/SHA256SUMS.txt" -o "${STAGE}/SHA256SUMS.txt"

echo "[DotCrew] Verifying SHA-256 checksum ..." >&2
(cd "$STAGE" && shasum -a 256 -c SHA256SUMS.txt)

echo "[DotCrew] Extracting DotCrew.app ..." >&2
mkdir -p "${STAGE}/unpack"
ditto -x -k "${STAGE}/${ARCHIVE}" "${STAGE}/unpack"
if [[ ! -d "${STAGE}/unpack/DotCrew.app" ]]; then
  echo "Archive did not contain DotCrew.app" >&2
  exit 1
fi

xattr -dr com.apple.quarantine "${STAGE}/unpack/DotCrew.app" 2>/dev/null || true

# Stop any running GUI instance cleanly before replacing the bundle (keep active MCP servers intact)
for pid in $(pgrep -f '/Applications/DotCrew.app/Contents/MacOS/DotCrew' 2>/dev/null || true); do
  cmd=$(ps -o args= -p "$pid" 2>/dev/null || true)
  case "$cmd" in
    *" mcp"*) ;;
    *) kill "$pid" 2>/dev/null || true ;;
  esac
done
sleep 0.5

DEST="/Applications/DotCrew.app"
if [[ ! -w "/Applications" ]]; then
  DEST="$HOME/Applications/DotCrew.app"
  mkdir -p "$HOME/Applications"
fi

rm -rf "$DEST"
ditto "${STAGE}/unpack/DotCrew.app" "$DEST"
codesign --verify --deep --strict "$DEST"

BIN="$DEST/Contents/MacOS/DotCrew"
"$BIN" --check
"$BIN" install-cli --json >/dev/null
"$BIN" sync-skills --json >/dev/null || true

if [[ "$ENABLE_AUTOSTART" -eq 1 ]]; then
  "$BIN" autostart on --json >/dev/null || true
fi

echo ""
echo "DotCrew installed: $DEST ($("$BIN" --version))"
echo "CLI linked:        $HOME/.local/bin/dotcrew"
echo ""
echo "Next steps:"
echo "  1. Grant macOS Accessibility permission once when prompted."
echo "  2. Connect your AI coding agent:"
echo "       dotcrew connect agy --write      # Antigravity (SEP-1865 live panel)"
echo "       dotcrew connect codex --write    # Codex CLI"
echo "       dotcrew connect claude --write   # Claude Code"
echo "       dotcrew connect cursor --write   # Cursor"
echo "  3. Optional persistent local Web Console (http://127.0.0.1:3858):"
echo "       dotcrew web --open   (or: dotcrew autostart on)"

if [[ "$OPEN_APP" -eq 1 ]]; then
  open -a "$DEST" || true
fi
