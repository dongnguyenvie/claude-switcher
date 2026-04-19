#!/bin/bash
# Build ClaudeSwitcher.app bundle from the Swift Package.
# Usage:
#   ./scripts/build.sh              # build into ./build/ClaudeSwitcher.app
#   ./scripts/build.sh --install    # also copy to /Applications
#   ./scripts/build.sh --open       # open the bundle after building

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="ClaudeSwitcher"
BUNDLE_ID="com.inolan.claude-switcher"
VERSION="0.1.1"
OUT_DIR="$ROOT/build"
APP_BUNDLE="$OUT_DIR/${APP_NAME}.app"

INSTALL=0
OPEN=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        --open)    OPEN=1 ;;
        -h|--help)
            grep '^#' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) echo "Unknown arg: $arg" >&2; exit 1 ;;
    esac
done

echo "==> Building release binary"
swift build -c release

BIN="$(swift build -c release --show-bin-path)/$APP_NAME"
[ -x "$BIN" ] || { echo "Build artifact missing: $BIN" >&2; exit 1; }

echo "==> Assembling $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
cp "$BIN" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>                 <string>Claude Switcher</string>
    <key>CFBundleDisplayName</key>          <string>Claude Switcher</string>
    <key>CFBundleExecutable</key>           <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>           <string>${BUNDLE_ID}</string>
    <key>CFBundlePackageType</key>          <string>APPL</string>
    <key>CFBundleShortVersionString</key>   <string>${VERSION}</string>
    <key>CFBundleVersion</key>              <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>       <string>13.0</string>
    <key>NSHighResolutionCapable</key>      <true/>
    <key>NSPrincipalClass</key>             <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc code signing"
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "==> Done: $APP_BUNDLE"

if [ "$INSTALL" -eq 1 ]; then
    echo "==> Installing to /Applications"
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP_BUNDLE" "/Applications/"
    echo "    /Applications/${APP_NAME}.app"
fi

if [ "$OPEN" -eq 1 ]; then
    open "$APP_BUNDLE"
fi
