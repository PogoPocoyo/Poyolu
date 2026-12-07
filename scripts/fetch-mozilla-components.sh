#!/usr/bin/env bash
# Fetches Mozilla's Swift package for its Rust components (logins, sync
# manager) into Vendor/MozillaRustComponents. Poyolu's Zen Passwords uses it.
#
# The package lives inside the firefox-ios repository (MPL-2.0). This pins a
# known commit; the package itself downloads a prebuilt XCFramework from
# Mozilla's build servers when Xcode resolves packages.
#
# To update: change FIREFOX_IOS_COMMIT, run this script, build, and check
# Poyolu/Passwords/LoginsEngine.swift still compiles against the new API.
set -euo pipefail

FIREFOX_IOS_COMMIT="${FIREFOX_IOS_COMMIT:-fb186fa7b8adeefd105bd0fa0f6fea7d71d9f585}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/Vendor/MozillaRustComponents"
STAMP="$DEST/.firefox-ios-commit"

if [[ -f "$STAMP" && "$(cat "$STAMP")" == "$FIREFOX_IOS_COMMIT" ]]; then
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
echo "$FIREFOX_IOS_COMMIT" > "$STAMP"
echo "Fetched Mozilla components at $FIREFOX_IOS_COMMIT into Vendor/MozillaRustComponents"
