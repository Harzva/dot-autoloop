#!/bin/bash
set -euo pipefail

# Backwards-compatible wrapper delegating to build-app.sh.
script_dir=$(cd "$(dirname "$0")" && pwd)
exec "$script_dir/build-app.sh" "$@"
