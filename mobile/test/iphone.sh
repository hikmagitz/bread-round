#!/bin/bash
# Needs a Mac. Runs the app in the iPhone simulator, puts another app in front, and checks that positions keep arriving.
cd "$(dirname "$0")"; ID=io.github.hikmagitz.amadrive; MIN=${MIN:-12}; mkdir -p out; rm -f out/points.log out/stop out/still
node server.mjs out/points.log > /dev/null & S=$!; trap 'kill $S' EXIT
D=$(xcrun simctl list devices available -j | node -e 'const d=JSON.parse(require("fs").readFileSync(0)).devices;console.log(Object.entries(d).filter(([k])=>k.includes("iOS")).flatMap(([,v])=>v).filter(x=>/^iPhone/.test(x.name)).pop().udid)')
xcrun simctl boot $D; xcrun simctl bootstatus $D -b >/dev/null
xcrun simctl install $D "$1" || exit 1
xcrun simctl privacy $D grant location $ID
xcrun simctl location $D start --speed=12 --interval=2 49.2300,6.9900 49.2900,7.0600 49.3500,7.1500
xcrun simctl launch $D $ID
for i in $(seq 60); do grep -q '"door"' out/points.log 2>/dev/null && break; sleep 1; done; sleep 2; xcrun simctl io $D screenshot out/iphone-door.png
for i in $(seq 60); do grep -q 'map tiles\|route ' out/points.log 2>/dev/null && break; sleep 2; done; sleep 3
xcrun simctl io $D screenshot out/iphone-open.png
xcrun simctl launch $D com.apple.Preferences; T0=$(($(date +%s)*1000)); sleep 5; xcrun simctl io $D screenshot out/iphone-other-app.png
sleep $((MIN*60-245)); xcrun simctl location $D set 49.3500,7.1500; sleep 240 # parked for the last four minutes
xcrun simctl ui $D appearance dark; xcrun simctl launch $D $ID; sleep 35; xcrun simctl io $D screenshot out/iphone-dark.png
touch out/stop; for i in $(seq 60); do grep -q '"stopped"' out/points.log && break; sleep 1; done; sleep 90
# Why the page was started again, if it was: what iOS says about the web view's processes, and how busy the Mac is.
uptime; xcrun simctl spawn $D log show --last 30m --style compact --predicate '(process CONTAINS "WebKit" OR process == "App" OR process CONTAINS "runningboard") AND (eventMessage CONTAINS[c] "ProcessDidTerminate" OR eventMessage CONTAINS[c] "unresponsive" OR eventMessage CONTAINS[c] "processDidTerminate" OR eventMessage CONTAINS[c] "memory limit" OR eventMessage CONTAINS[c] "didBecomeUnresponsive" OR eventMessage CONTAINS[c] "jetsam")' 2>/dev/null | cut -c1-260 | tail -25
find ~/Library/Logs/DiagnosticReports -name '*.ips' -mmin -40 2>/dev/null | grep -i "webkit\|App" | head -3 | while read f; do echo "CRASH $f"; head -c 1500 "$f"; done
node check.mjs out/points.log $T0 $MIN
