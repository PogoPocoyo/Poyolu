#!/usr/bin/env bash
# Fetches Mozilla's Swift package for its Rust components (logins, sync
# manager) into Vendor/MozillaRustComponents. Poyolu's Zen Passwords uses it.
#
# The package lives inside the firefox-ios repository (MPL-2.0). This pins a
# known commit, downloads the prebuilt XCFramework that commit names from
# Mozilla's build servers, checks its checksum, and adds the Info.plist
# Xcode needs to embed it (see patch-mozilla-package.py).
#
# To update: change FIREFOX_IOS_COMMIT, run this script, build, and check
# Poyolu/Passwords/LoginsEngine.swift still compiles against the new API.
set -euo pipefail

FIREFOX_IOS_COMMIT="${FIREFOX_IOS_COMMIT:-fb186fa7b8adeefd105bd0fa0f6fea7d71d9f585}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/Vendor/MozillaRustComponents"
STAMP="$DEST/.firefox-ios-commit"
STAMP_VALUE="$FIREFOX_IOS_COMMIT patched-1"

if [[ -f "$STAMP" && "$(cat "$STAMP")" == "$STAMP_VALUE" ]]; then
  echo "Mozilla components already at $FIREFOX_IOS_COMMIT"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
git -C "$WORK" init -q
git -C "$WORK" remote add origin https://github.com/mozilla-mobile/firefox-ios.git
git -C "$WORK" config core.sparseCheckout true
echo "MozillaRustComponents/" > "$WORK/.git/info/sparse-checkout"
git -C "$WORK" fetch -q --depth 1 --filter=blob:none origin "$FIREFOX_IOS_COMMIT"
git -C "$WORK" checkout -q FETCH_HEAD

rm -rf "$DEST"
mkdir -p "$ROOT/Vendor"
cp -R "$WORK/MozillaRustComponents" "$DEST"

{ read -r URL; read -r CHECKSUM; } < <(python3 "$ROOT/scripts/patch-mozilla-package.py" url "$DEST")
echo "Downloading $URL"
curl -fL --retry 3 -o "$WORK/xcframework.zip" "$URL"
ACTUAL="$(shasum -a 256 "$WORK/xcframework.zip" 2>/dev/null || sha256sum "$WORK/xcframework.zip")"
if [[ "${ACTUAL%% *}" != "$CHECKSUM" ]]; then
  echo "Checksum mismatch for the XCFramework: expected $CHECKSUM, got ${ACTUAL%% *}" >&2
  exit 1
fi
unzip -q "$WORK/xcframework.zip" -d "$WORK/xcframework"
FOUND="$(find "$WORK/xcframework" -maxdepth 2 -name MozillaRustComponents.xcframework -type d | head -1)"
test -n "$FOUND"
mv "$FOUND" "$DEST/MozillaRustComponents.xcframework"
python3 "$ROOT/scripts/patch-mozilla-package.py" apply "$DEST"
echo "$STAMP_VALUE" > "$STAMP"
echo "Fetched Mozilla components at $FIREFOX_IOS_COMMIT into Vendor/MozillaRustComponents"
