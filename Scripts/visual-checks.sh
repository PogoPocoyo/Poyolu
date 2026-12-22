#!/bin/bash
# Run from the repo root. Only the temporary simulator checkout is instrumented.
set -euo pipefail
out="$PWD/visuals"
mkdir -p "$out"
work=$(mktemp -d)
device=""
cleanup() {
  if [[ -n "${server:-}" ]]; then kill "$server" 2>/dev/null || true; fi
  if [[ -n "${recorder:-}" ]]; then kill -INT "$recorder" 2>/dev/null || true; fi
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
xcrun simctl boot "$device" &
boot=$!
git archive HEAD | tar -x -C "$work"
cd "$work"
python3 Scripts/prepare-visuals.py
echo "Compiling simulator app"
xcodebuild -quiet -project Poyolu.xcodeproj -scheme Poyolu -configuration Debug \
  -destination 'generic/platform=iOS Simulator' ARCHS="$(uname -m)" -derivedDataPath "$work/build" \
  CODE_SIGNING_ALLOWED=NO build
echo "Waiting for simulator"
wait "$boot"
xcrun simctl bootstatus "$device" -b
xcrun simctl ui "$device" appearance dark
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100
bundle=com.pogopocoyo.Poyolu
xcrun simctl install "$device" build/Build/Products/Debug-iphonesimulator/Poyolu.app
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
mkdir fixture
echo '<!doctype html><title>Night</title><body style="background:#141414;color:white"><h1>Night</h1></body>' >fixture/night.html
echo '<!doctype html><title>Day</title><body style="background:white;color:black"><h1>Day</h1></body>' >fixture/day.html
cat > fixture/scroll.html <<'HTML'
<!doctype html><title>Scroll</title><meta name="viewport" content="width=device-width,initial-scale=1">
<body style="margin:0;height:3600px;background:#1b1f26;color:white;font:24px system-ui">
<input><p style="margin-top:520px">Live page · retained scroll position</p></body>
HTML
python3 -m http.server 18543 --bind 127.0.0.1 --directory fixture &
server=$!
for screen in settings privacy shields suggestions large tabs history typing dark pinch appearance profiles downloads; do
  echo "$screen"
  rm -f "$data/tmp/"{ready,start-video,recording,failure}
  SIMCTL_CHILD_CAPTURE="$screen" xcrun simctl launch --terminate-running-process "$device" "$bundle"
  if [[ "$screen" == typing || "$screen" == dark ]]; then
    for i in {1..40}; do
      if [[ -f "$data/tmp/start-video" ]]; then break; fi
      sleep 1
    done
    test -e "$data/tmp/start-video" || { echo "Video fixture did not load"; exit 1; }
    # Wait for simctl to attach to the display. On a cold runner a fixed
    # three-second delay can miss the long-to-short command transition.
    log="$work/$screen-recorder.log"
    movie="$work/$screen.mp4"
    xcrun simctl io "$device" recordVideo --codec=h264 --force "$movie" >"$log" 2>&1 &
    recorder=$!
    for i in {1..18}; do
      if grep -q 'Recording started' "$log" || [[ -s "$movie" ]]; then break; fi
      kill -0 "$recorder" 2>/dev/null || { cat "$log"; exit 1; }
      sleep 1
    done
    # Record a settled initial state even when the encoder starts slowly.
    sleep 3
    touch "$data/tmp/recording"
  fi
  for i in {1..60}; do
    if [[ -f "$data/tmp/failure" ]]; then cat "$data/tmp/failure"; exit 1; fi
    if [[ -f "$data/tmp/ready" ]]; then break; fi
    sleep 1
  done
  test -f "$data/tmp/ready" || { echo "No ready signal for $screen"; exit 1; }
  if [[ -n "${recorder:-}" ]]; then
    kill -INT "$recorder"
    wait "$recorder" || test -s "$movie"
    cat "$log"
    mv "$movie" "$out/$screen.mp4"
    recorder=""
  fi
  cat "$data/tmp/ready" | tee "$out/$screen.txt"
  xcrun simctl io "$device" screenshot "$out/$screen.png"
done
python3 -m venv "$work/metrics"
"$work/metrics/bin/pip" install -q pillow==11.3.0 imageio-ffmpeg==0.6.0
"$work/metrics/bin/python" Scripts/check-visuals.py "$out"
