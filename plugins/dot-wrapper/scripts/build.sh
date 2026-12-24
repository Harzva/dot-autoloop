#!/bin/bash
set -euo pipefail

# Build release DotWorker binary and package to dist/DotWorker (or --out DIR).
# Does NOT touch or overwrite /Applications.
# Requires macOS 14+ and Xcode / Swift 5.9+ toolchain.

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)
dist_dir="${DOT_WORKER_DIST_DIR:-$repo_root/dist}"
scratch_path="${DOT_WORKER_SCRATCH_PATH:-}"
check_only=0
universal=0
jobs="${DOT_WORKER_BUILD_JOBS:-4}"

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
        *)
            echo "Usage: $0 [--check-only] [--universal] [--out DIR] [--scratch-path DIR] [--jobs N]" >&2
            exit 2
            ;;
    esac
done

cd "$repo_root"

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

# Avoid CommandLineTools SDKROOT interfering with Xcode Swift toolchain.
if [[ "${SDKROOT:-}" == /Library/Developer/CommandLineTools/* ]]; then
    unset SDKROOT
fi

swift_args=(-c release -j "$jobs" -Xswiftc -warnings-as-errors)
if [[ -n "$scratch_path" ]]; then
    swift_args+=(--scratch-path "$scratch_path")
fi

if [[ "$universal" -eq 1 ]]; then
    echo "[build.sh] Building DotWorker (Universal 2: arm64 + x86_64) ..." >&2
    swift build "${swift_args[@]}" --arch arm64 --arch x86_64
    bin_dir=$(swift build "${swift_args[@]}" --arch arm64 --arch x86_64 --show-bin-path)
else
    echo "[build.sh] Building DotWorker (native release) ..." >&2
    swift build "${swift_args[@]}"
    bin_dir=$(swift build "${swift_args[@]}" --show-bin-path)
fi

built_bin="$bin_dir/DotWorker"

if [[ ! -x "$built_bin" ]]; then
    echo "[build.sh] Built binary not found at $built_bin" >&2
    exit 1
fi

if [[ "$check_only" -eq 1 ]]; then
    "$built_bin" --version
    echo "[build.sh] Check-only build succeeded." >&2
    exit 0
fi

mkdir -p "$dist_dir"
tmp_out="$dist_dir/.DotWorker.tmp.$$"
cp "$built_bin" "$tmp_out"
chmod 0755 "$tmp_out"
mv -f "$tmp_out" "$dist_dir/DotWorker"

# Smoke check packaged binary
version_out=$("$dist_dir/DotWorker" --version)
"$dist_dir/DotWorker" --help >/dev/null

echo "Packaged binary: $dist_dir/DotWorker ($version_out)"
