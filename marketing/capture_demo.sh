#!/usr/bin/env bash
# Records the launch-video demo: a UI test drives the real app through a study run
# (pick 5K, type a goal, start, pause, finish, reflect, share) on an iPhone Pro Max
# simulator while the screen is recorded.
#   marketing/capture_demo.sh [simulator-udid]
# Writes marketing/launch-video/public/clips/demo.mp4 (1080 wide, 30 fps) and the tap
# log in marketing/build/demo/. The segment and tap times in launch-video/src/demo.tsx
# were measured from one recording; re-measure them after re-recording.
# Needs Xcode, ffmpeg, the xcodeproj gem (ships with CocoaPods) and network for Apple Maps.
set -euo pipefail
cd "$(dirname "$0")/.."
SIM="${1:-$(xcrun simctl list devices available | grep -E 'iPhone 1[5-9] Pro Max' | tail -1 | grep -oE '[0-9A-F-]{36}')}"
DD=marketing/build/DerivedData-appstore
OUT=marketing/build/demo
CAP=marketing/demo-capture

xcrun simctl boot "$SIM" 2>/dev/null || true
xcrun simctl bootstatus "$SIM" >/dev/null

echo "Building Roam (Debug) for $SIM…"
xcodebuild -project Roam.xcodeproj -scheme Roam -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath "$DD" build -quiet

echo "Building the demo UI test…"
ruby "$CAP/make_project.rb" >/dev/null
xcodebuild build-for-testing -project "$CAP/RoamDemo.xcodeproj" -scheme RoamDemoUITests \
  -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath "$CAP/dd" -quiet

echo "Recording (about 2 minutes)…"
python3 -I "$CAP/record.py" "$SIM" "$DD/Build/Products/Debug-iphonesimulator/Roam.app" "$OUT"

ffmpeg -v error -y -i "$OUT/demo-raw.mp4" -vf "fps=30,scale=1080:-2:flags=lanczos" \
  -c:v libx264 -crf 17 -preset slow -pix_fmt yuv420p -an marketing/launch-video/public/clips/demo.mp4
xcrun simctl status_bar "$SIM" clear || true
echo "Done → marketing/launch-video/public/clips/demo.mp4"
