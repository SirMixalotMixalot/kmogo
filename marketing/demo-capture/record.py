#!/usr/bin/env python3
"""Records the simulator while the DemoTour UI test drives Roam.

    python3 -I record.py <sim-udid> <app-path> <out-dir>

Writes <out-dir>/demo-raw.mp4, <out-dir>/marks.json (seconds from recording start) and test.log.
Logged marks read about 0.75 s later than the video frames they describe, so the tap times in
launch-video/src/demo.tsx were measured from the frames where each control reacts.
"""
import json
import os
import signal
import subprocess
import sys
import time

sim, app_path, out = sys.argv[1], sys.argv[2], sys.argv[3]
here = os.path.dirname(os.path.abspath(__file__))
os.makedirs(out, exist_ok=True)
raw = os.path.join(out, "demo-raw.mp4")

def run(*cmd, **kw):
    kw.setdefault("check", False)
    return subprocess.run(cmd, **kw)

# Fresh install so -demo seeds a new profile.
run("xcrun", "simctl", "terminate", sim, "com.roamstudy.Roam", capture_output=True)
run("xcrun", "simctl", "uninstall", sim, "com.roamstudy.Roam", capture_output=True)
run("xcrun", "simctl", "install", sim, app_path, check=True)
run("xcrun", "simctl", "status_bar", sim, "override", "--time", "9:41", "--batteryState", "charged",
    "--batteryLevel", "100", "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4",
    "--operatorName", "")
# Show the home screen while waiting, not a stale app.
run("xcrun", "simctl", "launch", sim, "com.apple.Preferences", capture_output=True)
run("xcrun", "simctl", "terminate", sim, "com.apple.Preferences", capture_output=True)

if os.path.exists(raw):
    os.remove(raw)
rec = subprocess.Popen(["xcrun", "simctl", "io", sim, "recordVideo", "--codec=h264", "--force", raw],
                       stderr=subprocess.PIPE, text=True)
t0 = None
for line in rec.stderr:
    if "Recording started" in line:
        t0 = time.time()
        break
if t0 is None:
    sys.exit("recorder never started")

log_path = os.path.join(out, "test.log")
with open(log_path, "w") as log:
    test = subprocess.run(
        ["xcodebuild", "test-without-building", "-project", os.path.join(here, "RoamDemo.xcodeproj"),
         "-scheme", "RoamDemoUITests", "-destination", f"platform=iOS Simulator,id={sim}",
         "-derivedDataPath", os.path.join(here, "dd")],
        stdout=log, stderr=subprocess.STDOUT)

time.sleep(0.5)
rec.send_signal(signal.SIGINT)
rec.wait()

marks = []
with open(log_path) as f:
    for line in f:
        i = line.find("DEMO ")
        if i < 0 or "DEMO_" in line:
            continue
        parts = line[i:].split()
        if len(parts) >= 5:
            try:
                marks.append({"event": parts[1], "t": round(float(parts[2]) - t0, 3),
                              "x": float(parts[3]), "y": float(parts[4])})
            except ValueError:
                pass
with open(os.path.join(out, "marks.json"), "w") as f:
    json.dump(marks, f, indent=1)
print("test exit", test.returncode)
for m in marks:
    print(f'{m["t"]:8.2f}  {m["event"]:<22} {m["x"]:.0f},{m["y"]:.0f}')
