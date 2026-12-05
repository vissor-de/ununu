#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vissor

# Builds a signed Release of Ununu into release/Ununu.app.
#
#   scripts/build-release.sh [version] [build]
#
# version and build default to MARKETING_VERSION and CURRENT_PROJECT_VERSION in app/project.yml.
#
# Every release is signed with the same certificate, "Vissor Ununu Signing", because macOS keeps Full Disk Access
# for an app by its signature: a release signed with another certificate makes every user grant it again. The
# certificate lives in the maintainer's keychain, never in this repository. Contributors do not need it; Debug
# builds and CI sign ad hoc or not at all.

set -euo pipefail

IDENTITY="Vissor Ununu Signing"
BACKUP_README="$HOME/Documents/Ununu signing/README.txt"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT/app"
OUT="$ROOT/release"

setting() {
    sed -n "s/^ *$1: *\"\{0,1\}\([^\"]*\)\"\{0,1\} *$/\1/p" "$APP_DIR/project.yml" | head -n 1
}

VERSION="${1:-$(setting MARKETING_VERSION)}"
BUILD="${2:-$(setting CURRENT_PROJECT_VERSION)}"
if [ -z "$VERSION" ] || [ -z "$BUILD" ]; then
    echo "error: could not read the version and build from app/project.yml. Give them: $0 1.0.0 1" >&2
    exit 1
fi

if ! grep -q "\"$IDENTITY\"" <<< "$(security find-identity -v -p codesigning)"; then
    echo "error: the signing identity \"$IDENTITY\" is not in your keychain." >&2
    echo "Release builds are signed with Vissor's certificate. To set it up on this Mac, follow" >&2
    echo "  $BACKUP_README" >&2
    echo "Contributors do not need it: build Debug as CONTRIBUTING.md describes." >&2
    exit 1
fi

echo "Building Ununu $VERSION ($BUILD), signed with \"$IDENTITY\""

cd "$APP_DIR"
xcodegen generate --quiet

rm -rf "$OUT/Ununu.app" "$OUT/DerivedData"
mkdir -p "$OUT"

xcodebuild -project Ununu.xcodeproj -scheme Ununu -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$OUT/DerivedData" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="" \
    ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS="--timestamp=none" \
    MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
    -quiet build

ditto "$OUT/DerivedData/Build/Products/Release/Ununu.app" "$OUT/Ununu.app"
APP="$OUT/Ununu.app"

echo
echo "Verifying the signature"
codesign --verify --deep --strict --verbose=2 "$APP"

echo
echo "Designated requirement"
codesign -d -r- "$APP" 2>&1

echo
echo "Built $APP"
echo "Version $(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString) ($(defaults read "$APP/Contents/Info.plist" CFBundleVersion))"
