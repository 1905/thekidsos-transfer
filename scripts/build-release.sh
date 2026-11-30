#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${1:-1.0.0}"
ARCH="$(uname -m)"
DIST_DIR="$ROOT_DIR/dist"
DERIVED_DIR="$ROOT_DIR/build/DerivedData"
APP_NAME="TheKids Transfer.app"

echo "==> Generating Xcode project..."
xcodegen generate

echo "==> Building Release v${VERSION} (${ARCH})..."
xcodebuild \
  -project TheKidsTransfer.xcodeproj \
  -scheme TheKidsTransfer \
  -configuration Release \
  -derivedDataPath "$DERIVED_DIR" \
  ARCHS="$ARCH" \
  ONLY_ACTIVE_ARCH=YES \
  MARKETING_VERSION="$VERSION" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=YES \
  build

BUILT_APP="$DERIVED_DIR/Build/Products/Release/$APP_NAME"
if [ ! -d "$BUILT_APP" ]; then
  echo "ERROR: Built app not found at $BUILT_APP" >&2
  exit 1
fi

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"
OUT_APP="$DIST_DIR/$APP_NAME"
cp -R "$BUILT_APP" "$OUT_APP"

ACTUAL_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$OUT_APP/Contents/Info.plist")"
if [ "$ACTUAL_VERSION" != "$VERSION" ]; then
  echo "ERROR: Expected CFBundleShortVersionString=$VERSION but got $ACTUAL_VERSION" >&2
  exit 1
fi

echo "==> Embedding libmtp and libusb for standalone distribution..."
BREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
LIBMTP_DIR="$BREW_PREFIX/opt/libmtp"
LIBUSB_DIR="$BREW_PREFIX/opt/libusb"
LIBMTP_SRC="$(readlink -f "$LIBMTP_DIR/lib/libmtp.9.dylib" 2>/dev/null || echo "$LIBMTP_DIR/lib/libmtp.9.dylib")"
LIBUSB_SRC="$(readlink -f "$LIBUSB_DIR/lib/libusb-1.0.0.dylib" 2>/dev/null || echo "$LIBUSB_DIR/lib/libusb-1.0.0.dylib")"

FRAMEWORKS_DIR="$OUT_APP/Contents/Frameworks"
LICENSES_DIR="$OUT_APP/Contents/Resources/Licenses"
mkdir -p "$FRAMEWORKS_DIR" "$LICENSES_DIR"
cp "$LIBMTP_SRC" "$FRAMEWORKS_DIR/libmtp.9.dylib"
cp "$LIBUSB_SRC" "$FRAMEWORKS_DIR/libusb-1.0.0.dylib"
chmod 755 "$FRAMEWORKS_DIR/libmtp.9.dylib" "$FRAMEWORKS_DIR/libusb-1.0.0.dylib"

# Bundle MIT + upstream LGPL-2.1 license notices inside the app bundle.
cp "$ROOT_DIR/LICENSE" "$LICENSES_DIR/LICENSE.txt"
cp "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$LICENSES_DIR/THIRD_PARTY_LICENSES.md"
[ -f "$LIBMTP_DIR/COPYING" ] && cp "$LIBMTP_DIR/COPYING" "$LICENSES_DIR/libmtp-COPYING.txt"
[ -f "$LIBUSB_DIR/COPYING" ] && cp "$LIBUSB_DIR/COPYING" "$LICENSES_DIR/libusb-COPYING.txt"

BIN="$OUT_APP/Contents/MacOS/TheKids Transfer"

# Rewrite install names so the app has zero Homebrew / external path dependencies.
install_name_tool -id "@rpath/libusb-1.0.0.dylib" "$FRAMEWORKS_DIR/libusb-1.0.0.dylib"
install_name_tool -id "@rpath/libmtp.9.dylib" "$FRAMEWORKS_DIR/libmtp.9.dylib"

OLD_USB_REF="$(otool -L "$FRAMEWORKS_DIR/libmtp.9.dylib" | awk '/libusb/{print $1}' | head -n 1)"
if [ -n "$OLD_USB_REF" ]; then
  install_name_tool -change "$OLD_USB_REF" "@loader_path/libusb-1.0.0.dylib" "$FRAMEWORKS_DIR/libmtp.9.dylib"
fi

OLD_MTP_REF="$(otool -L "$BIN" | awk '/libmtp/{print $1}' | head -n 1)"
if [ -n "$OLD_MTP_REF" ]; then
  install_name_tool -change "$OLD_MTP_REF" "@rpath/libmtp.9.dylib" "$BIN"
fi

echo "==> Verifying standalone dylib linkage and macOS deployment target (<= 14.0)..."
for target in "$BIN" "$FRAMEWORKS_DIR/libmtp.9.dylib" "$FRAMEWORKS_DIR/libusb-1.0.0.dylib"; do
  echo "--- $target ---"
  otool -L "$target"
  if otool -L "$target" | grep -qE '/opt/homebrew|/usr/local'; then
    echo "ERROR: External Homebrew/local dylib reference remains in $target!" >&2
    exit 1
  fi
  MINOS="$(otool -l "$target" | awk '/minos /{print $2; exit}')"
  if [ -n "$MINOS" ]; then
    MAJOR="${MINOS%%.*}"
    echo "minos=$MINOS"
    if [ "$MAJOR" -gt 14 ]; then
      echo "ERROR: $target requires macOS $MINOS (exceeds deployment target 14.0)!" >&2
      exit 1
    fi
  fi
done

echo "==> Ad-hoc signing standalone bundle (inside-out, no --deep on sign)..."
codesign --force --sign - "$FRAMEWORKS_DIR/libusb-1.0.0.dylib"
codesign --force --sign - "$FRAMEWORKS_DIR/libmtp.9.dylib"
codesign --force --sign - --entitlements "$ROOT_DIR/TheKidsTransfer/TheKidsTransfer.entitlements" "$OUT_APP"
codesign --verify --deep --strict "$OUT_APP"

echo "==> Creating DMG..."
DMG_STAGE="$DIST_DIR/dmg-stage"
mkdir -p "$DMG_STAGE"
cp -R "$OUT_APP" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"

DMG_PATH="$DIST_DIR/TheKidsTransfer-${VERSION}-${ARCH}.dmg"
hdiutil create \
  -volname "TheKids Transfer" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH"
rm -rf "$DMG_STAGE"

echo "==> Done! (v${ACTUAL_VERSION})"
shasum -a 256 "$DMG_PATH"
ls -lh "$OUT_APP" "$DMG_PATH"
