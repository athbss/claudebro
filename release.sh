#!/bin/bash
# Builds Claude Bro, zips it, and publishes it to the sync server so every
# machine can self-update ("בדוק עדכונים" or the daily automatic check).
#
# Usage: ADMIN_TOKEN=... ./release.sh [server-url]
set -euo pipefail
cd "$(dirname "$0")"

SERVER="${1:-https://claudebro.amiteam.io}"
: "${ADMIN_TOKEN:?set ADMIN_TOKEN}"

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)

./build.sh release

echo "==> zipping v$VERSION"
ZIP="build/ClaudeBro-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/ClaudeBro.app "$ZIP"

echo "==> uploading to $SERVER"
curl -sf -X PUT \
  -H "Authorization: Bearer $ADMIN_TOKEN" \
  --data-binary @"$ZIP" \
  "$SERVER/v1/admin/app?version=$VERSION"
echo
echo "==> published v$VERSION"
