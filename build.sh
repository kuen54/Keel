#!/bin/bash
set -euo pipefail

# Ensure bare `swiftc` can locate the macOS SDK even in a non-interactive shell
# (interactive logins resolve it via the default toolchain, but cron / CI / agent
# shells may not — without this, compiling `import Cocoa` fails with "no such
# module 'Cocoa'"). Only fills SDKROOT when unset, so an explicit override wins.
: "${SDKROOT:=$(xcrun --show-sdk-path --sdk macosx)}"
export SDKROOT
if [ -z "${CLANG_MODULE_CACHE_PATH:-}" ] && [ ! -w "${HOME}/Library/Caches" ]; then
    export CLANG_MODULE_CACHE_PATH="/tmp/keel-clang-module-cache-$(id -u)"
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Keel"
BUILD_DIR="$SCRIPT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DIST_DIR="$SCRIPT_DIR/dist"
DMG_NAME="$APP_NAME.dmg"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SCRIPT_DIR/Info.plist")

SKIP_DMG=0
for arg in "$@"; do
    if [ "$arg" = "--skip-dmg" ]; then
        SKIP_DMG=1
    fi
done

echo "🔨 Building $APP_NAME v$VERSION..."

# ── Step 1: Compile Swift (Universal Binary: arm64 + x86_64) ──
echo "  [1/4] Compiling Swift (universal binary)..."
mkdir -p "$BUILD_DIR"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 8)"
swiftc -j "$JOBS" "$SCRIPT_DIR/Sources/"*.swift \
    -o "$BUILD_DIR/${APP_NAME}_arm64" \
    -framework Cocoa \
    -framework Carbon \
    -framework Security \
    -framework UserNotifications \
    -lsqlite3 \
    -O \
    -target arm64-apple-macosx13.0
swiftc -j "$JOBS" "$SCRIPT_DIR/Sources/"*.swift \
    -o "$BUILD_DIR/${APP_NAME}_x86_64" \
    -framework Cocoa \
    -framework Carbon \
    -framework Security \
    -framework UserNotifications \
    -lsqlite3 \
    -O \
    -target x86_64-apple-macosx13.0
lipo -create \
    "$BUILD_DIR/${APP_NAME}_arm64" \
    "$BUILD_DIR/${APP_NAME}_x86_64" \
    -output "$BUILD_DIR/$APP_NAME"
rm -f "$BUILD_DIR/${APP_NAME}_arm64" "$BUILD_DIR/${APP_NAME}_x86_64"

echo "  ✅ Compiled (universal: arm64 + x86_64)"

# ── Step 1.5: Generate app icon ──
echo "  [1.5/4] Generating app icon..."
swiftc "$SCRIPT_DIR/generate_icon.swift" "$SCRIPT_DIR/Sources/KeelLogo.swift" \
    -framework Cocoa -framework ImageIO \
    -o "$BUILD_DIR/generate_icon"
# Icon generator only runs once at build time on the build machine — host arch
# (swiftc default) is always correct, no -target / universal binary needed.
"$BUILD_DIR/generate_icon" "$BUILD_DIR/AppIcon.iconset" "$BUILD_DIR/AppIcon.icns"
iconutil -c icns "$BUILD_DIR/AppIcon.iconset" -o "$BUILD_DIR/AppIcon.icns" 2>/dev/null || [ -s "$BUILD_DIR/AppIcon.icns" ]
echo "  ✅ Icon generated"

# ── Step 2: Create .app bundle ──
echo "  [2/4] Creating .app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/$APP_NAME"   "$APP_BUNDLE/Contents/MacOS/"
cp "$SCRIPT_DIR/Info.plist"  "$APP_BUNDLE/Contents/"
cp "$BUILD_DIR/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/"

bash "$SCRIPT_DIR/scripts/verify_fonts.sh"
mkdir -p "$APP_BUNDLE/Contents/Resources/Fonts"
cp "$SCRIPT_DIR"/Resources/Fonts/* "$APP_BUNDLE/Contents/Resources/Fonts/"

# Zero-Python bundle guard: fail the build if any .py file slips into the .app bundle
BUNDLED_PY="$(find "$APP_BUNDLE" -name '*.py' -print)"
if [ -n "$BUNDLED_PY" ]; then
    echo "  ❌ ERROR: Unexpected Python file(s) found in app bundle:"
    printf '%s\n' "$BUNDLED_PY" | sed 's/^/       /'
    exit 1
fi
echo "  ✅ Zero-Python bundle verified (0 .py files in $APP_NAME.app)"

# Code sign.
# - When CODESIGN_IDENTITY is set (e.g. Developer ID Application for notarized release),
#   sign with hardened runtime + secure timestamp and fail loudly if signing fails.
# - Otherwise prefer a stable local self-signed identity so every rebuild keeps a
#   CONSTANT code identity (cert-based Designated Requirement; run setup_signing.sh once),
#   falling back to ad-hoc `-` when absent (e.g. CI).
SIGN_IDENTITY="Keel Self-Signed"
SIGNED=0
if [ -n "${CODESIGN_IDENTITY:-}" ]; then
    if SIGN_OUT="$(codesign --force --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$APP_BUNDLE" 2>&1)"; then
        echo "  ✅ Signed with CODESIGN_IDENTITY ($CODESIGN_IDENTITY, hardened runtime)"
        SIGNED=1
    else
        echo "  ❌ ERROR: signing with CODESIGN_IDENTITY ($CODESIGN_IDENTITY) failed. codesign said:"
        printf '%s\n' "$SIGN_OUT" | sed 's/^/       /'
        exit 1
    fi
elif security find-certificate -c "$SIGN_IDENTITY" >/dev/null 2>&1; then
    if SIGN_OUT="$(codesign --force --sign "$SIGN_IDENTITY" "$APP_BUNDLE" 2>&1)"; then
        echo "  ✅ Signed with stable identity ($SIGN_IDENTITY)"
        SIGNED=1
    else
        echo "  ⚠️  Signing with stable identity failed, falling back to ad-hoc. codesign said:"
        printf '%s\n' "$SIGN_OUT" | sed 's/^/       /'
    fi
fi
if [ "$SIGNED" = "0" ]; then
    if SIGN_OUT="$(codesign --force --sign - "$APP_BUNDLE" 2>&1)"; then
        echo "  ✅ Ad-hoc signed (run setup_signing.sh for a stable identity)"
        SIGNED=1
    else
        echo "  ❌ ERROR: ad-hoc signing failed. codesign said:"
        printf '%s\n' "$SIGN_OUT" | sed 's/^/       /'
        exit 1
    fi
fi

# Verify the signature — a broken/partial signature must fail the build, not ship.
if VERIFY_OUT="$(codesign --verify --deep --strict "$APP_BUNDLE" 2>&1)"; then
    echo "  ✅ Signature verified (codesign --verify --deep --strict)"
else
    echo "  ❌ ERROR: code signature verification failed:"
    printf '%s\n' "$VERIFY_OUT" | sed 's/^/       /'
    exit 1
fi

echo "  ✅ Bundle ready: $APP_BUNDLE"

# ── Step 3: Create DMG ──
echo "  [3/4] Creating DMG..."
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

STAGING="$BUILD_DIR/dmg-staging"
trap 'rm -rf "$STAGING"' EXIT
rm -rf "$STAGING"
mkdir -p "$STAGING"
cp -R "$APP_BUNDLE" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

cat > "$STAGING/README.txt" << EOF
Keel v$VERSION
==============

Native macOS menu bar and notch telemetry for Antigravity, Codex and Claude Code.
Use any one of the three sources or combine them on equal terms. Keel runs on
macOS 13 or later on Apple Silicon and Intel. The native scanner needs no Python.

Installation
  1. Drag Keel.app into Applications and launch it.
  2. If macOS blocks a trusted build, use System Settings > Privacy & Security
     > Open Anyway. For a verified download, the Terminal alternative is
       xattr -cr /Applications/Keel.app
  3. Click the Keel mark in the menu bar. Choose Notch in the display settings
     to move the panel to the top of the screen.

Multi-agent command bar
  Click a source to include or exclude it across Cost, Tokens, Time, Live and Plan.
  Keep one or more active. Choose enabled sources under Data & Shortcuts.
  ⌥+Click    Solo a source. Repeat to restore all enabled sources.
  ⌥1–3       Toggle a source by its position in the command bar.
  ⌥0         Restore all enabled sources.

  Each glyph animates independently. A bridge marks an active relay.
  In 04 Live, selected children stay visible even when their parent is filtered.
  The collapsed Notch/MenuBar scope badge identifies the current selection.
  WAIT/ERR alerts pass through from every enabled source, even when filtered.

Shortcuts
  ⌥⇧A         Show or hide the panel
  ⌘1–5        Switch tabs
  ⌘R          Refresh data
  ⌘E          Preview and export a specimen card
  Esc         Dismiss the current view

Data and history
  Usage estimates come from local agent records. Pricing, plan quota and update
  checks can use the network. Keel stores monthly archives in
  ~/Library/Application Support/Keel/archive/ and caches in ~/Library/Caches/Keel/.
  Optional Cloud Sync supports a chosen folder or iCloud Drive at
  ~/Library/Mobile Documents/com~apple~CloudDocs/Keel/.
  If an AGYMonitor archive is detected, Data & Shortcuts offers a one-time read-only
  import. The original archive and settings are left untouched.
EOF

if [ "$SKIP_DMG" = "1" ]; then
    echo "  ⏭️  Skipping hdiutil DMG creation (--skip-dmg)"
else
    rm -f "$DIST_DIR/$DMG_NAME"
    hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$STAGING" \
        -ov \
        -format UDZO \
        "$DIST_DIR/$DMG_NAME"

    echo "  ✅ DMG created"
fi

# Clean up staging folder so build/dmg-staging/Keel.app doesn't linger
# and trigger duplicate Spotlight / LaunchServices registrations.
rm -rf "$STAGING"

# ── Step 4: Summary ──
echo ""
echo "========================================="
echo "✅ Build complete!"
echo ""
echo "  App:  $APP_BUNDLE"
echo "  DMG:  $DIST_DIR/$DMG_NAME"
echo ""
echo "  To run now:  open \"$APP_BUNDLE\""
echo "  To share:    send $DIST_DIR/$DMG_NAME"
echo "========================================="
