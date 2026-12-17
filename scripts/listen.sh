#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BIN="$ROOT_DIR/.build/Phase1Harness.app/Contents/MacOS/Phase1Harness"

if [ ! -x "$APP_BIN" ]; then
    "$ROOT_DIR/scripts/build_phase1_app.sh" release
fi

exec "$APP_BIN" --listen "$@"
