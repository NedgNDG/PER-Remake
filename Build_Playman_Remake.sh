#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

if command -v python3 >/dev/null 2>&1; then
    exec python3 tools/playman_builder.py "$@"
elif command -v python >/dev/null 2>&1; then
    exec python tools/playman_builder.py "$@"
else
    echo "ERROR: Python 3 not found. Please install Python 3.10+." >&2
    exit 1
fi
