#!/bin/bash
# Needs a running emulator. A customer: the privacy page and the driver's number open outside the app.
cd "$(dirname "$0")"; ID=io.github.hikmagitz.amadrive; mkdir -p out; rm -f out/client.log
CLIENT=1 node server.mjs out/client.log > /dev/null & S=$!; trap 'kill $S' EXIT
adb reverse tcp:8787 tcp:8787; adb install -r ../android/app/build/outputs/apk/debug/app-debug.apk || exit 1
adb shell am start -n $ID/.MainActivity
until_log(){ for i in $(seq 120); do grep -q "$1" out/client.log 2>/dev/null && return; sleep 1; done; echo "no log line: $1"; }
front(){ adb shell dumpsys activity activities | grep -m1 -i 'ResumedActivity'; }
until_log 'hidden true'; sleep 4; P=$(front); echo "privacy page: $P"; adb exec-out screencap -p > out/android-privacy.png
adb shell am start -n $ID/.MainActivity; until_log 'call next'; sleep 6; C=$(front); echo "call: $C"; adb exec-out screencap -p > out/android-call.png
grep '"log"' out/client.log | cut -c1-160
grep -q 'frame eta=.*position=false' out/client.log || { echo 'FAILED: the look at the app as a customer did not open'; exit 1; }
echo "$P" | grep -qi 'chrome\|browser' || { echo 'FAILED: the privacy page did not open the browser'; exit 1; }
echo "$C" | grep -qi 'dial\|phone\|contacts' || { echo 'FAILED: the number did not open the dialler'; exit 1; }
echo PASSED
