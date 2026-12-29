#!/bin/bash
# Needs a running emulator. Screen off, unplugged, another app in front, then the phone must keep sending.
cd "$(dirname "$0")"; ID=io.github.hikmagitz.amadrive; MIN=${MIN:-12}; mkdir -p out; rm -f out/points.log out/stop out/still
node server.mjs out/points.log > /dev/null & S=$!; trap 'kill $S' EXIT
adb reverse tcp:8787 tcp:8787
adb install -r ../android/app/build/outputs/apk/debug/app-debug.apk || exit 1
for p in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION POST_NOTIFICATIONS; do adb shell pm grant $ID android.permission.$p; done
adb shell settings put secure location_mode 3
# About 80 metres every 5 seconds, like a van in town.
( i=0; while kill -0 $S 2>/dev/null; do adb emu geo fix $(awk -v i=$i 'BEGIN{printf "%.5f %.5f",6.99+i*.0008,49.23+i*.0005}') >/dev/null; [ -e out/still ] || i=$((i+1)); sleep 5; done ) &
adb shell am start -n $ID/.MainActivity
for i in $(seq 60); do grep -q '"door"' out/points.log 2>/dev/null && break; sleep 1; done; sleep 2; adb exec-out screencap -p > out/android-door.png; sleep 5; adb exec-out screencap -p > out/android-door-later.png
for i in $(seq 60); do grep -q 'map tiles\|route ' out/points.log 2>/dev/null && break; sleep 2; done; sleep 3
adb exec-out screencap -p > out/android-open.png
adb shell cmd statusbar expand-notifications; sleep 2; adb exec-out screencap -p > out/android-notice.png; adb shell cmd statusbar collapse
adb shell am start -a android.settings.SETTINGS; sleep 3
adb shell dumpsys battery unplug; adb shell input keyevent KEYCODE_SLEEP; T0=$(($(date +%s)*1000))
sleep $((MIN*60-240)); touch out/still; sleep 240; # parked for the last four minutes
 adb shell dumpsys power | grep -m1 mWakefulness
adb shell input keyevent KEYCODE_WAKEUP; adb shell wm dismiss-keyguard; adb shell cmd uimode night yes; adb shell am start -n $ID/.MainActivity; sleep 35; adb exec-out screencap -p > out/android-dark.png
touch out/stop; for i in $(seq 60); do grep -q '"stopped"' out/points.log && break; sleep 1; done; sleep 90
if adb shell dumpsys activity services $ID | grep -q 'isForeground=true'; then echo "FAILED: the location service still runs after stop"; exit 1; fi
adb logcat -d | grep -i 'capacitor\|amadrive' | tail -300 > out/android.log
node check.mjs out/points.log $T0 $MIN || exit 1
# A customer: the privacy page and the driver's number open outside the app.
kill $S; sleep 2; adb shell pm clear $ID; CLIENT=1 node server.mjs out/client.log > /dev/null & S=$!; sleep 2; adb shell am start -n $ID/.MainActivity
front(){ adb shell dumpsys activity activities | grep -m1 -i 'ResumedActivity' ; }
for i in $(seq 90); do grep -q 'outside link' out/client.log && break; sleep 1; done; echo "privacy page: $(front)"; adb exec-out screencap -p > out/android-privacy.png; adb shell am start -n $ID/.MainActivity
for i in $(seq 60); do grep -q 'call pressed' out/client.log && break; sleep 1; done; sleep 2; echo "call: $(front)"; adb exec-out screencap -p > out/android-call.png
grep '"log"' out/client.log | cut -c1-160
front | grep -qi 'dial\|phone\|contacts' || { echo 'FAILED: the number did not open the dialler'; exit 1; }
