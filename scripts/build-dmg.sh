#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vissor

# Packs a signed release of Ununu into release/Ununu-<version>.dmg and signs the disk image.
#
#   scripts/build-dmg.sh [app]
#
# app defaults to release/Ununu.app, as scripts/build-release.sh leaves it. The version comes from the app's
# Info.plist. Needs create-dmg (brew install create-dmg) and the "Vissor Ununu Signing" certificate
# (CONTRIBUTING.md "Release builds"). create-dmg lays out the window with Finder, so macOS may ask once whether
# the terminal may control Finder.

set -euo pipefail

IDENTITY="Vissor Ununu Signing"
BACKUP_README="$HOME/Documents/Ununu signing/README.txt"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/release"
APP="${1:-$OUT/Ununu.app}"
BACKGROUND_1X="$ROOT/design/dmg/background.png"
BACKGROUND_2X="$ROOT/design/dmg/background@2x.png"

if [ ! -d "$APP" ]; then
    echo "error: no app at $APP. Build it first with scripts/build-release.sh." >&2
    exit 1
fi
if ! command -v create-dmg >/dev/null; then
    echo "error: create-dmg is missing. Install it with: brew install create-dmg" >&2
    exit 1
fi
if ! grep -q "\"$IDENTITY\"" <<< "$(security find-identity -v -p codesigning)"; then
    echo "error: the signing identity \"$IDENTITY\" is not in your keychain. See $BACKUP_README" >&2
    exit 1
fi

VERSION="$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString)"
DMG="$OUT/Ununu-$VERSION.dmg"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/source"
ditto "$APP" "$WORK/source/Ununu.app"

# One background with both resolutions, so Finder picks the sharp one on Retina displays.
tiffutil -cathidpicheck "$BACKGROUND_1X" "$BACKGROUND_2X" -out "$WORK/background.tiff"

mkdir -p "$OUT"
rm -f "$DMG"

echo "Building $DMG"
create-dmg \
    --volname "Ununu" \
    --background "$WORK/background.tiff" \
    --window-pos 200 120 \
    --window-size 660 400 \
    --icon-size 128 \
    --text-size 13 \
    --icon "Ununu.app" 165 215 \
    --hide-extension "Ununu.app" \
    --app-drop-link 495 215 \
    --format UDZO \
    --hdiutil-quiet \
    "$DMG" "$WORK/source"

echo
echo "Signing the disk image"
codesign --sign "$IDENTITY" --timestamp=none "$DMG"
codesign --verify --strict --verbose=2 "$DMG"

echo
echo "Disk image: $DMG"
echo "Size:       $(stat -f %z "$DMG") bytes ($(du -h "$DMG" | cut -f 1))"
echo "SHA-256:    $(shasum -a 256 "$DMG" | cut -d ' ' -f 1)"
