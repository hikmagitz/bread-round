#!/bin/bash
# Needs a Mac. Pictures of the top of the screen in the dark look, with iOS's own blur at the edges (YES) and without it (NO).
cd "$(dirname "$0")"; ID=io.github.hikmagitz.amadrive; mkdir -p out
D=$(xcrun simctl list devices available -j | node -e 'const d=JSON.parse(require("fs").readFileSync(0)).devices;const l=Object.entries(d).filter(([k])=>k.includes("iOS-2")).sort().flatMap(([k,v])=>v.map(x=>({...x,k}))).filter(x=>/^iPhone 17/.test(x.name));console.error(l.at(-1).name,l.at(-1).k);console.log(l.at(-1).udid)')
xcrun simctl boot $D; xcrun simctl bootstatus $D -b >/dev/null; xcrun simctl ui $D appearance dark; xcrun simctl location $D start --speed=12 --interval=1 49.2300,6.9900 49.2900,7.0600 49.3500,7.1500
for e in YES NO; do
  rm -f out/points.log; LOADED=1 node server.mjs out/points.log > /dev/null & S=$!
  xcrun simctl uninstall $D $ID; xcrun simctl install $D "$1" || exit 1; xcrun simctl privacy $D grant location $ID; xcrun simctl launch $D $ID -edges $e
  for m in '"door"' '"full map' '"scrolled"' '"own map'; do for i in $(seq 90); do grep -q "$m" out/points.log 2>/dev/null && break; sleep 1; done; sleep 1; n=$(echo "$m" | tr -dc a-z); xcrun simctl io $D screenshot out/edge-$n-$e.png; done
  kill $S; sleep 2
done
