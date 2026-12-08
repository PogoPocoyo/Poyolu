#!/usr/bin/env python3
"""Points Vendor/MozillaRustComponents at a local, patched copy of Mozilla's
XCFramework and drops the Focus targets Poyolu doesn't use.

Mozilla's prebuilt MozillaRustComponents.framework has no Info.plist, and
Xcode refuses to embed a framework without one ("did not contain an
Info.plist"). Firefox for iOS wraps it in its own framework target; Poyolu
adds a minimal Info.plist instead.

Usage: patch-mozilla-package.py <package dir>
Prints the XCFramework URL and checksum on the first run (step "url"),
then patches Package.swift and the unzipped framework (step "apply").
"""
import pathlib
import plistlib
import re
import sys

step, package_dir = sys.argv[1], pathlib.Path(sys.argv[2])
manifest = package_dir / "Package.swift"
text = manifest.read_text()

if step == "url":
    url = re.search(r'^let url = "([^"]+)"', text, re.M).group(1)
    checksum = re.search(r'^let checksum = "([0-9a-f]{64})"', text, re.M).group(1)
    print(url)
    print(checksum)
    sys.exit(0)

assert step == "apply"
xcframework = package_dir / "MozillaRustComponents.xcframework"
version = re.search(r'^let version = "([^"]+)"', text, re.M).group(1)
short_version = ".".join(version.split(".")[:2])

for framework in xcframework.glob("*/MozillaRustComponents.framework"):
    info = framework / "Info.plist"
    if info.exists():
        continue
    platforms = ["iPhoneSimulator"] if "simulator" in framework.parent.name else ["iPhoneOS"]
    with info.open("wb") as handle:
        plistlib.dump({
            "CFBundleDevelopmentRegion": "en",
            "CFBundleExecutable": "MozillaRustComponents",
            "CFBundleIdentifier": "org.mozilla.MozillaRustComponents",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": "MozillaRustComponents",
            "CFBundlePackageType": "FMWK",
            "CFBundleShortVersionString": short_version,
            "CFBundleVersion": version,
            "CFBundleSupportedPlatforms": platforms,
            "MinimumOSVersion": "15.0",
        }, handle)
    print(f"Added Info.plist to {framework.relative_to(package_dir)}")

# Use the local copy instead of the download, and drop the Focus product.
text = re.sub(r'(\.binaryTarget\(\s*name: "MozillaRustComponents",).*?checksum: checksum',
              r'\1\n            path: "MozillaRustComponents.xcframework"', text, count=1, flags=re.S)
text = re.sub(r'\s*\.library\(name: "FocusRustComponents"[^\n]*', "", text)
text = re.sub(r'\s*\.target\(\s*name: "FocusAppServices",.*?\n        \),', "", text, count=1, flags=re.S)
text = re.sub(r'\s*\.binaryTarget\(\s*name: "FocusRustComponents",.*?\n        \),', "", text, count=1, flags=re.S)
assert 'path: "MozillaRustComponents.xcframework"' in text and "Focus" not in text.split("let package")[1]
manifest.write_text(text)
print("Package.swift now uses the local XCFramework")
