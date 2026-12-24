#!/bin/bash
set -euo pipefail

# Build and sign DotCrew.app (macOS 14+ native menu-bar app, Observatory WKWebView, CLI & stdio MCP server).
# Usage:
#   bash scripts/build-app.sh [--check-only] [--universal] [--ad-hoc] [--out DIR] [--scratch-path DIR] [--jobs N] [--version VER] [--sign-identity NAME] [--bundle-id ID]
#
# Never writes .build/ or dist/ inside the Git repo when --out and --scratch-path point outside (or defaults cleanly to a temp scratch).

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)

check_only=0
universal=0
ad_hoc=0
dist_dir="${DOTCREW_DIST_DIR:-$repo_root/dist}"
scratch_path="${DOTCREW_SCRATCH_PATH:-}"
jobs="${DOTCREW_BUILD_JOBS:-4}"
sign_identity="${DOTCREW_SIGN_IDENTITY:-}"
bundle_id="${DOTCREW_BUNDLE_ID:-io.github.harzva.dotcrew}"
version_override=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check-only)
            check_only=1
            shift
            ;;
        --universal)
            universal=1
            shift
            ;;
        --ad-hoc)
            ad_hoc=1
            shift
            ;;
        --out)
            dist_dir="$2"
            shift 2
            ;;
        --scratch-path)
            scratch_path="$2"
            shift 2
            ;;
        --jobs|-j)
            jobs="$2"
            shift 2
            ;;
        --version)
            version_override="${2#v}"
            shift 2
            ;;
        --sign-identity)
            sign_identity="$2"
            shift 2
            ;;
        --bundle-id)
            bundle_id="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 [--check-only] [--universal] [--ad-hoc] [--out DIR] [--scratch-path DIR] [--jobs N] [--version VER] [--sign-identity NAME] [--bundle-id ID]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--check-only] [--universal] [--ad-hoc] [--out DIR] [--scratch-path DIR] [--jobs N] [--version VER] [--sign-identity NAME] [--bundle-id ID]" >&2
            exit 2
            ;;
    esac
done

cd "$repo_root"

if [[ -n "$version_override" ]]; then
    app_version="$version_override"
elif [[ -f "$repo_root/VERSION" ]]; then
    app_version=$(tr -d ' \t\r\n' < "$repo_root/VERSION")
else
    app_version="0.2.0"
fi

# Verify VERSION file matches DotCrewInfo.version when no explicit --version override is set.
if [[ -z "$version_override" && -f "$repo_root/Sources/DotCrewCore/Contracts.swift" ]]; then
    swift_ver=$(awk -F'"' '/public static let version = / {print $2; exit}' "$repo_root/Sources/DotCrewCore/Contracts.swift")
    if [[ -n "$swift_ver" && "$swift_ver" != "$app_version" ]]; then
        echo "[build-app.sh] Version mismatch: VERSION='$app_version' vs Contracts.swift='$swift_ver'" >&2
        exit 1
    fi
fi

# Derive a numeric CFBundleVersion from semver (e.g. 0.2.0 -> 200, 1.2.3 -> 10203)
IFS='.' read -r ver_maj ver_min ver_pat _ <<< "${app_version%%-*}"
app_build=$(( ${ver_maj:-0} * 10000 + ${ver_min:-2} * 100 + ${ver_pat:-0} ))
if [[ "$app_build" -le 0 ]]; then
    app_build=1
fi

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

# Avoid CommandLineTools SDKROOT interfering with Xcode Swift toolchain / SwiftUI macros.
if [[ "${SDKROOT:-}" == /Library/Developer/CommandLineTools/* ]]; then
    unset SDKROOT
fi

stage=$(mktemp -d "${TMPDIR:-/tmp}/dotcrew-build.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT

effective_scratch="$scratch_path"
if [[ -z "$effective_scratch" ]]; then
    effective_scratch="$stage/swift-scratch"
fi

swift_args=(-c release -j "$jobs" --scratch-path "$effective_scratch" -Xswiftc -warnings-as-errors)

if [[ "$universal" -eq 1 ]]; then
    echo "[build-app.sh] Building DotCrew $app_version (Universal 2: arm64 + x86_64) ..." >&2
    swift build "${swift_args[@]}" --arch arm64 --arch x86_64 --product DotCrew
    bin_dir=$(swift build "${swift_args[@]}" --arch arm64 --arch x86_64 --show-bin-path)
else
    echo "[build-app.sh] Building DotCrew $app_version (native release) ..." >&2
    swift build "${swift_args[@]}" --product DotCrew
    bin_dir=$(swift build "${swift_args[@]}" --show-bin-path)
fi

built_bin="$bin_dir/DotCrew"
if [[ ! -x "$built_bin" ]]; then
    echo "[build-app.sh] Built binary not found at $built_bin" >&2
    exit 1
fi

app="$stage/DotCrew.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/DotCrew.iconset"

# Generate 1024x1024 icon PNG via zero-dependency CoreGraphics script and convert to DotCrew.icns
if [[ -f "$repo_root/Assets/generate-icon.swift" ]]; then
    echo "[build-app.sh] Generating DotCrew.icns ..." >&2
    swift "$repo_root/Assets/generate-icon.swift" "$stage/DotCrew-1024.png"
    for n in 16 32 128 256 512; do
        sips -z "$n" "$n" "$stage/DotCrew-1024.png" --out "$stage/DotCrew.iconset/icon_${n}x${n}.png" >/dev/null
        sips -z "$((n*2))" "$((n*2))" "$stage/DotCrew-1024.png" --out "$stage/DotCrew.iconset/icon_${n}x${n}@2x.png" >/dev/null
    done
    iconutil -c icns "$stage/DotCrew.iconset" -o "$app/Contents/Resources/DotCrew.icns"
else
    echo "[build-app.sh] Missing Assets/generate-icon.swift" >&2
    exit 1
fi

cp "$built_bin" "$app/Contents/MacOS/DotCrew"
chmod 0755 "$app/Contents/MacOS/DotCrew"

if [[ -f "$repo_root/SKILL.md" ]]; then
    cp "$repo_root/SKILL.md" "$app/Contents/Resources/SKILL.md"
fi
if [[ -f "$repo_root/README.md" ]]; then
    cp "$repo_root/README.md" "$app/Contents/Resources/README.md"
fi

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>DotCrew</string>
  <key>CFBundleExecutable</key><string>DotCrew</string>
  <key>CFBundleIconFile</key><string>DotCrew.icns</string>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>DotCrew</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$app_version</string>
  <key>CFBundleVersion</key><string>$app_build</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAccessibilityUsageDescription</key><string>DotCrew uses macOS Accessibility locally to inspect status and relay prompts with ChatGPT.app (Dot / ChatGPT).</string>
</dict>
</plist>
PLIST

if [[ "$check_only" -eq 1 ]]; then
    "$app/Contents/MacOS/DotCrew" --version
    "$app/Contents/MacOS/DotCrew" --check
    echo "[build-app.sh] Check-only build succeeded (not signed, not written to dist)." >&2
    exit 0
fi

find_cert_hash() {
    local name="$1"
    security find-identity -p codesigning 2>/dev/null \
        | awk -F '"' -v target="$name" '$2==target {split($1,f," "); print f[2]}' \
        | sort -u | head -n 1
}

if [[ "$ad_hoc" -eq 1 || -z "$sign_identity" ]]; then
    echo "[build-app.sh] Ad-hoc signing DotCrew.app ..." >&2
    codesign --force --deep --sign - "$app"
    codesign --verify --deep --strict "$app"
else
    cert=$(find_cert_hash "$sign_identity")
    if [[ ! "$cert" =~ ^[0-9A-Fa-f]{40}$ ]]; then
        echo "[build-app.sh] Signing identity '$sign_identity' not found in Keychain." >&2
        exit 1
    fi
    rule="identifier \"$bundle_id\" and certificate leaf = H\"$cert\""
    codesign --force --deep --timestamp=none --sign "$cert" --requirements "=designated => $rule" "$app"
    codesign --verify --deep --strict -R "=$rule" "$app"
    echo "[build-app.sh] Signed DotCrew.app with '$sign_identity' ($cert)." >&2
fi

# Run built-in release smoke check on the signed app bundle executable
version_out=$("$app/Contents/MacOS/DotCrew" --version)
"$app/Contents/MacOS/DotCrew" --check

mkdir -p "$dist_dir"
if [[ -d "$dist_dir/DotCrew.app" ]]; then
    mv "$dist_dir/DotCrew.app" "$stage/previous.app"
fi
mv "$app" "$dist_dir/DotCrew.app"

arch_info=$(lipo -info "$dist_dir/DotCrew.app/Contents/MacOS/DotCrew" 2>/dev/null || echo "unknown")
echo "Packaged app bundle: $dist_dir/DotCrew.app ($version_out) [$arch_info]"
