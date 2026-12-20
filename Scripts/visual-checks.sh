#!/bin/bash
# Run from the repo root. Only the temporary simulator checkout is instrumented.
set -euo pipefail
out="$PWD/visuals"
mkdir -p "$out"
work=$(mktemp -d)
device=""
cleanup() {
  if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
runtime=$(xcrun simctl list runtimes available -j | python3 -c 'import json,sys
r=[x for x in json.load(sys.stdin)["runtimes"] if x["identifier"].split(".")[-1].startswith("iOS-") and x["isAvailable"]]
print(max(r,key=lambda x:tuple(map(int,x["version"].split("."))))["identifier"])')
echo "$runtime" | tee "$out/runtime.txt"
device=$(xcrun simctl create Poyolu-Test com.apple.CoreSimulator.SimDeviceType.iPhone-15-Pro-Max "$runtime")
echo "Booting $device"
xcrun simctl boot "$device"
git archive HEAD | tar -x -C "$work"
cd "$work"
python3 Scripts/prepare-visuals.py
echo "Compiling simulator app"
xcodebuild -quiet -project Poyolu.xcodeproj -scheme Poyolu -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$work/build" \
  CODE_SIGNING_ALLOWED=NO build
echo "Waiting for simulator"
xcrun simctl bootstatus "$device" -b
xcrun simctl ui "$device" appearance dark
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100
bundle=com.pogopocoyo.Poyolu
xcrun simctl install "$device" build/Build/Products/Debug-iphonesimulator/Poyolu.app
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
for screen in settings privacy shields suggestions large; do
  rm -f "$data/tmp/ready"
  SIMCTL_CHILD_CAPTURE="$screen" xcrun simctl launch --terminate-running-process "$device" "$bundle"
  for i in {1..40}; do
    if [[ -f "$data/tmp/ready" ]]; then break; fi
    sleep 1
  done
  test -f "$data/tmp/ready" || { echo "No ready signal for $screen"; exit 1; }
  cat "$data/tmp/ready" | tee "$out/$screen.txt"
  xcrun simctl io "$device" screenshot "$out/$screen.png"
done
if [[ -f Scripts/check-visuals.swift ]]; then swift Scripts/check-visuals.swift "$out"; fi
