#!/usr/bin/env bash
# Smoke-tests the exported macOS app: runs it headless and windowed with --quit-after,
# for the title screen (main scene) and the main world (res://scenes/main.tscn).
# Fails on a non-zero exit, SCRIPT ERROR, or missing-file / load errors.
#   tools/export_smoke.sh [path/to/Lanterns Above the Mist.app]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/build/Lanterns Above the Mist.app}"
BIN="$APP/Contents/MacOS/Lanterns Above the Mist"
FRAMES="${SMOKE_FRAMES:-600}"
FAILURES=0

if [ ! -d "$APP" ]; then
  echo "FAIL: app bundle not found: $APP"
  exit 1
fi
if [ ! -x "$BIN" ]; then
  BIN="$(find "$APP/Contents/MacOS" -maxdepth 1 -type f -perm +111 | head -n 1)"
fi
if [ -z "${BIN:-}" ] || [ ! -x "$BIN" ]; then
  echo "FAIL: executable not found inside $APP/Contents/MacOS"
  exit 1
fi
echo "App: $APP"
echo "Binary: $BIN"
echo "Size: $(du -sh "$APP" | cut -f1)"

log_dir="$(mktemp -d)"
trap 'rm -rf "$log_dir"' EXIT

run_case() {
  local label="$1"; shift
  local log="$log_dir/$label.log"
  echo "--- $label: $*"
  "$BIN" "$@" >"$log" 2>&1
  local code=$?
  local bad=0
  if [ "$code" -ne 0 ]; then
    echo "FAIL [$label]: exit code $code"
    bad=1
  fi
  if grep -nE "SCRIPT ERROR|Parse Error|Invalid call|Nonexistent function" "$log" >/dev/null; then
    echo "FAIL [$label]: script errors:"
    grep -nE "SCRIPT ERROR|Parse Error|Invalid call|Nonexistent function" "$log" | head -n 20
    bad=1
  fi
  if grep -nEi "Failed to load|Failed loading|Resource file not found|No loader found|Cannot open file|Error opening file|Can't open file|File not found|No such file|missing file" "$log" >/dev/null; then
    echo "FAIL [$label]: missing-file / load errors:"
    grep -nEi "Failed to load|Failed loading|Resource file not found|No loader found|Cannot open file|Error opening file|Can't open file|File not found|No such file|missing file" "$log" | head -n 20
    bad=1
  fi
  if [ "$bad" -eq 0 ]; then
    echo "PASS [$label]"
  else
    echo "--- $label log tail:"
    tail -n 40 "$log"
    FAILURES=$((FAILURES + 1))
  fi
}

# Title screen (default main scene): headless then windowed.
run_case title_headless --headless --quit-after "$FRAMES"
run_case title_windowed --quit-after "$FRAMES"
# Main world scene: headless then windowed.
run_case world_headless --headless --quit-after "$FRAMES" res://scenes/main.tscn
run_case world_windowed --quit-after "$FRAMES" res://scenes/main.tscn

if [ "$FAILURES" -ne 0 ]; then
  echo "Result: $FAILURES failure(s)"
  exit 1
fi
echo "Result: all smoke runs passed"
exit 0
