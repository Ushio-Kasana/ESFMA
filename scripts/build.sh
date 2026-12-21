#!/bin/bash
# Build ESFMA.app with the portable tools in ~/Documents/tools.
# Nothing is installed system-wide: Zig + the macOS SDK in that folder do the build.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/ESFMA.app"
BIN="$APP/Contents/MacOS/ESFMA"
NEW_BIN="$APP/Contents/MacOS/ESFMA.new"

if [ -f "$HOME/Documents/tools/env.sh" ]; then
    # Portable tools (compiler wrapper + macOS SDK), installed by the author.
    source "$HOME/Documents/tools/env.sh"
    SDK="${SDKROOT:-$HOME/Documents/tools/sdk/MacOSX26.1.sdk}"
else
    # Normal Mac or GitHub Actions runner: use the Xcode Command Line Tools.
    SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
fi
if [ -z "${SDK:-}" ] || [ ! -d "$SDK" ]; then
    echo "Error: macOS SDK not found. Install the Xcode Command Line Tools, or put the portable tools at $HOME/Documents/tools." >&2
    exit 1
fi
if ! command -v cc >/dev/null 2>&1; then
    echo "Error: no C compiler (cc or clang) found." >&2
    exit 1
fi
if ! command -v /usr/bin/codesign >/dev/null 2>&1; then
    echo "Note: codesign not found; the app will be unsigned." >&2
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
rm -f "$NEW_BIN"

# Compile to a temporary name so a failed build never replaces a working app.
set +e
cc -fobjc-arc -O2 -Wall -Wno-unused-function \
    -I "$SDK/usr/include" \
    -framework Cocoa \
    -o "$NEW_BIN" \
    "$ROOT"/Sources/*.m
status=$?
set -e
if [ $status -ne 0 ] || [ ! -s "$NEW_BIN" ]; then
    rm -f "$NEW_BIN"
    echo "Build failed. The existing app was not changed." >&2
    exit 1
fi
mv -f "$NEW_BIN" "$BIN"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/Support/AppIcon.icns" ]; then
    cp "$ROOT/Support/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

if [ -x /usr/bin/codesign ]; then
    if ! /usr/bin/codesign --force --sign - "$APP" 2>/tmp/esfma-codesign.log; then
        cat /tmp/esfma-codesign.log >&2
        rm -f /tmp/esfma-codesign.log
        echo "Error: code signing failed." >&2
        exit 1
    fi
    rm -f /tmp/esfma-codesign.log
    if ! /usr/bin/codesign --verify --strict "$APP" >/dev/null 2>&1; then
        echo "Error: signature check failed." >&2
        exit 1
    fi
fi

echo "Built $APP"
if pgrep -f "$BIN" >/dev/null 2>&1; then
    echo "Note: ESFMA is running. Quit and reopen it to use the new build."
fi
echo "Run it with: open \"$APP\""
