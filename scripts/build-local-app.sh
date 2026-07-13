#!/usr/bin/env bash
# Builds a local, single-architecture, signed .app for testing on this Mac.
#
# Unlike build-universal-dmg.sh (release/distribution: universal binary,
# requires a Developer ID Application certificate, builds a DMG, and
# notarizes), this script is for local development only: it builds for the
# host architecture and signs with whatever identity is available, falling
# back through Developer ID Application -> Apple Development -> ad-hoc. It
# never notarizes (ad-hoc and Apple Development identities are not eligible).
#
# A real .app with Info.plist + entitlements is required to exercise TCC
# (camera/mic) correctly — `swift run` alone does not provide this, since
# Package.swift excludes both files from the executable target.
#
# Env vars:
#   SIGN_IDENTITY   Explicit codesigning identity name. Default: auto-pick a
#                   Developer ID Application identity if present in the
#                   login keychain, else an Apple Development identity, else
#                   ad-hoc ("-").
#   APP_VERSION     Overrides the VERSION file.
#   BUNDLE_ID       Overrides the default bundle id.
#   INSTALL         Set to 0 to skip copying the built app to /Applications
#                   (default: 1).

set -euo pipefail

APP_NAME="1132 Fixer"
EXECUTABLE_NAME="1132 Fixer"
TARGET_NAME="1132Fixer"
BUNDLE_ID="${BUNDLE_ID:-com.1132fixer.1132-Fixer}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION_FILE="$ROOT_DIR/VERSION"
MIN_MACOS_FILE="$ROOT_DIR/MIN_MACOS_VERSION"
ENTITLEMENTS_FILE="$ROOT_DIR/Sources/1132Fixer/1132Fixer.entitlements"
SOURCE_INFO_PLIST="$ROOT_DIR/Sources/1132Fixer/Info.plist"
SOURCE_APP_ICON="$ROOT_DIR/Sources/1132Fixer/Resources/AppIcon.png"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE_DIR="$DIST_DIR/$APP_NAME.app"

APP_VERSION="${APP_VERSION:-}"
if [[ -z "$APP_VERSION" ]]; then
  if [[ -f "$VERSION_FILE" ]]; then
    APP_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
  else
    echo "Missing VERSION file: $VERSION_FILE" >&2
    exit 1
  fi
fi

MIN_MACOS="${MIN_MACOS:-}"
if [[ -z "$MIN_MACOS" && -f "$MIN_MACOS_FILE" ]]; then
  MIN_MACOS="$(tr -d '[:space:]' < "$MIN_MACOS_FILE")"
fi

SIGN_IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  echo "==> No SIGN_IDENTITY set; auto-selecting a local signing identity"
  DEV_ID_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | grep '"Developer ID Application' \
    | head -n 1 \
    | sed -E 's/.*"([^"]+)".*/\1/' || true)"
  if [[ -n "$DEV_ID_IDENTITY" ]]; then
    SIGN_IDENTITY="$DEV_ID_IDENTITY"
  else
    APPLE_DEV_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
      | grep '"Apple Development' \
      | head -n 1 \
      | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    if [[ -n "$APPLE_DEV_IDENTITY" ]]; then
      SIGN_IDENTITY="$APPLE_DEV_IDENTITY"
    else
      echo "  No Developer ID or Apple Development identity found in the login keychain; falling back to ad-hoc (-)."
      SIGN_IDENTITY="-"
    fi
  fi
fi
echo "==> Signing identity: $SIGN_IDENTITY"

echo "==> swift build -c release"
cd "$ROOT_DIR"
swift build -c release
BIN_PATH="$(swift build -c release --show-bin-path)"
EXECUTABLE_SRC="$BIN_PATH/$EXECUTABLE_NAME"
if [[ ! -x "$EXECUTABLE_SRC" ]]; then
  echo "error: build product not found: $EXECUTABLE_SRC" >&2
  exit 1
fi

echo "==> Assembling $APP_BUNDLE_DIR"
rm -rf "$APP_BUNDLE_DIR"
mkdir -p "$APP_BUNDLE_DIR/Contents/MacOS" "$APP_BUNDLE_DIR/Contents/Resources"
cp "$EXECUTABLE_SRC" "$APP_BUNDLE_DIR/Contents/MacOS/$EXECUTABLE_NAME"
chmod +x "$APP_BUNDLE_DIR/Contents/MacOS/$EXECUTABLE_NAME"

RESOURCE_BUNDLE="$BIN_PATH/${EXECUTABLE_NAME}_${TARGET_NAME}.bundle"
if [[ -d "$RESOURCE_BUNDLE" ]]; then
  cp -R "$RESOURCE_BUNDLE" "$APP_BUNDLE_DIR/Contents/Resources/"
fi

if [[ ! -f "$SOURCE_INFO_PLIST" ]]; then
  echo "Missing Info.plist: $SOURCE_INFO_PLIST" >&2
  exit 1
fi
cp "$SOURCE_INFO_PLIST" "$APP_BUNDLE_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $EXECUTABLE_NAME" "$APP_BUNDLE_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP_BUNDLE_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName $APP_NAME" "$APP_BUNDLE_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$APP_BUNDLE_DIR/Contents/Info.plist"
if [[ -n "$MIN_MACOS" ]]; then
  /usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $MIN_MACOS" "$APP_BUNDLE_DIR/Contents/Info.plist"
fi

if [[ -f "$SOURCE_APP_ICON" ]]; then
  cp "$SOURCE_APP_ICON" "$APP_BUNDLE_DIR/Contents/Resources/AppIcon.png"
fi

if [[ ! -f "$ENTITLEMENTS_FILE" ]]; then
  echo "Missing entitlements file: $ENTITLEMENTS_FILE" >&2
  exit 1
fi

echo "==> Signing app bundle ($SIGN_IDENTITY)"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --options runtime --entitlements "$ENTITLEMENTS_FILE" --sign "$SIGN_IDENTITY" "$APP_BUNDLE_DIR"
else
  codesign --force --deep --options runtime --timestamp --identifier "$BUNDLE_ID" --entitlements "$ENTITLEMENTS_FILE" --sign "$SIGN_IDENTITY" "$APP_BUNDLE_DIR"
fi
codesign --verify --strict --verbose=2 "$APP_BUNDLE_DIR"
echo "==> Entitlements embedded in signature:"
codesign -d --entitlements :- "$APP_BUNDLE_DIR" 2>/dev/null | grep -iE 'camera|audio-input|apple-events' || echo "WARNING: camera/mic entitlements not found after signing"

if [[ "${INSTALL:-1}" != "0" ]]; then
  INSTALLED_APP="/Applications/$APP_NAME.app"
  echo "==> Installing to $INSTALLED_APP"
  if rm -rf "$INSTALLED_APP" && ditto "$APP_BUNDLE_DIR" "$INSTALLED_APP"; then
    echo "Installed: $INSTALLED_APP"
  else
    echo "WARNING: could not copy to /Applications (permissions?); the built app is still available at $APP_BUNDLE_DIR" >&2
  fi
fi

echo ""
echo "==> Done"
echo "App: $APP_BUNDLE_DIR"
echo "Run: open \"$APP_BUNDLE_DIR\""
