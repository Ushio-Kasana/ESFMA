#!/bin/bash
# End-to-end test for ESFMA on a real USB drive.
# Run with the USB drive plugged in. Quit the test apps before you start.
#
#   scripts/e2e_test.sh scan                      list volumes, apps, data folders
#   scripts/e2e_test.sh phase1 "<USB name>" [app ...]   snapshot + transfer (auto-picks apps)
#   scripts/e2e_test.sh verify "<USB name>" [app ...]   after you unplug and replug the drive
#   scripts/e2e_test.sh phase2 "<USB name>" [app ...]   restore + verify + clean up
#
# phase1 and phase2 stop ESFMA while they use the same config, then start it again.
# State and snapshots live in /tmp/esfma-e2e/. The snapshots hold SHA-256 hashes,
# so every file is compared by content, not just by size.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATE="/tmp/esfma-e2e"
HARNESS="$STATE/e2e_harness"
ESFMA_APP="$ROOT/dist/ESFMA.app"
ESFMA_BIN="$ESFMA_APP/Contents/MacOS/ESFMA"
VERIFY="$ROOT/scripts/e2e_verify.py"

if [ ! -f "$HOME/Documents/tools/env.sh" ]; then
    echo "Error: portable tools not found at $HOME/Documents/tools/env.sh" >&2
    exit 1
fi
source "$HOME/Documents/tools/env.sh"
SDK="${SDKROOT:-$HOME/Documents/tools/sdk/MacOSX26.1.sdk}"
mkdir -p "$STATE"

build_harness() {
    if [ ! -x "$HARNESS" ] || [ "$ROOT/scripts/e2e_harness.m" -nt "$HARNESS" ] || \
       [ "$ROOT/Sources/ESFMACore.m" -nt "$HARNESS" ] || [ "$ROOT/Sources/ESFMACore.h" -nt "$HARNESS" ]; then
        echo "Building test harness..."
        cc -fobjc-arc -O2 -I "$SDK/usr/include" -I "$ROOT/Sources" -framework Cocoa \
            -o "$HARNESS" "$ROOT/scripts/e2e_harness.m" "$ROOT/Sources/ESFMACore.m" 2>"$STATE/build.log" || {
                grep -a "error:" "$STATE/build.log" >&2 || cat "$STATE/build.log" >&2
                exit 1
            }
    fi
}

stop_esfma() {
    pkill -f "$ESFMA_BIN" 2>/dev/null || true
    sleep 1
}

start_esfma() {
    open "$ESFMA_APP"
    sleep 1
}

apps_file() { echo "$STATE/apps.txt"; }

resolve_apps() {
    # $1 = volume name, rest = optional app paths/bundle IDs
    local vol="$1"; shift
    local list="$STATE/scan_before.txt"
    if [ $# -gt 0 ]; then
        printf '%s\n' "$@" > "$(apps_file)"
        return 0
    fi
    if [ -s "$(apps_file)" ] && [ "${KEEP_APPS:-0}" = "1" ]; then return 0; fi
    "$HARNESS" scan > "$list"
    local pick
    pick="$(python3 "$VERIFY" pick "$list" | tee "$STATE/pick.txt")"
    local mas nonmas
    mas="$(printf '%s\n' "$pick" | sed -n 's/^PICK_MAS\t//p')"
    nonmas="$(printf '%s\n' "$pick" | sed -n 's/^PICK_NONMAS\t//p')"
    if [ -z "$nonmas" ]; then
        echo "No non-App-Store app with 5 MB - 2 GB of data was found (apps still running are skipped). Pass an app path yourself." >&2
        printf '%s\n' "$pick" >&2
        exit 1
    fi
    if [ -z "$mas" ]; then
        echo "No App Store app with real data was found." >&2
        printf '%s\n' "$pick" >&2
        echo "Open and use one App Store app once (for example QuickShade, QQ or WeChat), quit it, then run phase1 again." >&2
        exit 1
    fi
    printf '%s\n%s\n' "$nonmas" "$mas" > "$(apps_file)"
}

check_not_running() {
    # $1 = app path -> ask Info.plist for the bundle id, check running processes
    local app="$1" bid
    bid="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null || true)"
    if [ -n "$bid" ] && pgrep -f "$app/Contents/MacOS/" >/dev/null 2>&1; then
        echo "Error: $app is running. Quit it first." >&2
        exit 1
    fi
    return 0
}

cmd_scan() {
    build_harness
    "$HARNESS" scan
}

cmd_phase1() {
    local vol="${1:?volume name needed}"
    shift || true
    build_harness
    stop_esfma
    resolve_apps "$vol" "$@"
    local list="$STATE/scan_before.txt"
    "$HARNESS" scan > "$list"
    if ! grep -q "^VOL	" "$list"; then
        echo "No USB drive found. Plug it in and run again." >&2
        grep "^VOL" "$list" >&2 || true
        start_esfma
        exit 1
    fi
    local app name
    while IFS= read -r app; do
        [ -z "$app" ] && continue
        name="$(basename "$app" .app)"
        check_not_running "$app"
        local manifest="$STATE/manifest_$(echo "$name" | /usr/bin/tr ' /:' '___').json"
        python3 "$VERIFY" snapshot "$list" "$app" "$manifest"
        echo "--- Transfer to USB: $app -> $vol"
        "$HARNESS" transfer "$vol" "$app" | tee "$STATE/transfer.log" || true
        if ! grep -q "^RESULT	OK" "$STATE/transfer.log"; then
            echo "Transfer failed for $app. See above." >&2
            continue
        fi
        "$HARNESS" scan > "$STATE/scan_after_transfer.txt"
        python3 "$VERIFY" check "$STATE/scan_after_transfer.txt" "$app" "$manifest" usb || \
            echo "VERIFY FAILED right after transfer for $app" >&2
    done < "$(apps_file)"
    echo
    echo "Transfer phase done. Now UNPLUG the USB drive, plug it in again, then run:"
    echo "  \"$ROOT/scripts/e2e_test.sh\" verify \"$vol\""
    echo "and then:"
    echo "  \"$ROOT/scripts/e2e_test.sh\" phase2 \"$vol\""
    start_esfma
}

cmd_verify() {
    local vol="${1:?volume name needed}"
    shift || true
    build_harness
    local list="$STATE/scan_verify.txt"
    "$HARNESS" scan > "$list"
    if ! grep -q "^VOL	.*	.*$vol" "$list"; then
        echo "Volume \"$vol\" is not mounted. Plug the drive in." >&2
        grep "^VOL" "$list" >&2 || true
        exit 1
    fi
    local app
    while IFS= read -r app; do
        [ -z "$app" ] && continue
        local name manifest
        name="$(basename "$app" .app)"
        manifest="$STATE/manifest_$(echo "$name" | /usr/bin/tr ' /:' '___').json"
        echo "--- Verify after replug: $app"
        python3 "$VERIFY" check "$list" "$app" "$manifest" usb || echo "VERIFY FAILED after replug for $app" >&2
    done < "$(apps_file)"
}

cmd_phase2() {
    local vol="${1:?volume name needed}"
    shift || true
    build_harness
    stop_esfma
    if [ $# -gt 0 ]; then
        printf '%s\n' "$@" > "$(apps_file)"
    fi
    local app
    while IFS= read -r app; do
        [ -z "$app" ] && continue
        local name manifest
        name="$(basename "$app" .app)"
        manifest="$STATE/manifest_$(echo "$name" | /usr/bin/tr ' /:' '___').json"
        check_not_running "$app"
        echo "--- Bring back to Mac: $app"
        "$HARNESS" restore "$vol" "$app" | tee "$STATE/restore.log" || true
        if ! grep -q "^RESULT	OK" "$STATE/restore.log"; then
            echo "Restore failed for $app. See above." >&2
            continue
        fi
        "$HARNESS" scan > "$STATE/scan_after_restore.txt"
        if python3 "$VERIFY" check "$STATE/scan_after_restore.txt" "$app" "$manifest" local; then
            echo "--- USB folder check:"
            local safe
            safe="$(printf '%s' "$name" | /usr/bin/tr '/:' '--')"
            if [ -d "/Volumes/$vol/ESFMA/$safe" ]; then
                echo "Leftover files under /Volumes/$vol/ESFMA/$safe:"
                find "/Volumes/$vol/ESFMA/$safe" -type f | head -10
            else
                echo "PASS USB app folder removed"
            fi
        else
            echo "VERIFY FAILED after restore for $app" >&2
        fi
    done < "$(apps_file)"
    echo
    echo "Restore phase done. ESFMA config now:"
    python3 - "$HOME/Library/Application Support/ESFMA/config.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print("  records:", len(d.get("records", [])), "knownApps:", len(d.get("knownApps", [])))
PY
    start_esfma
}

case "${1:-}" in
    scan) cmd_scan ;;
    phase1) shift; cmd_phase1 "$@" ;;
    verify) shift; cmd_verify "$@" ;;
    phase2) shift; cmd_phase2 "$@" ;;
    *) sed -n '2,12p' "$0"; exit 2 ;;
esac
