#!/bin/bash
# Needs a Mac. Takes pictures on an iPhone without a home button, with and without iOS's own blur at the edges.
cd "$(dirname "$0")"; ID=io.github.hikmagitz.amadrive; mkdir -p out
D=$(xcrun simctl list devices available -j | node -e 'const d=JSON.parse(require("fs").readFileSync(0)).devices;const l=Object.entries(d).filter(([k])=>k.includes("iOS-26")).sort().flatMap(([,v])=>v).filter(x=>/^iPhone 17/.test(x.name));console.error(l.at(-1).name);console.log(l.at(-1).udid)')
xcrun simctl boot $D; xcrun simctl bootstatus $D -b >/dev/null; xcrun simctl location $D set 49.2300,6.9900
for edges in YES NO; do
  rm -f out/points.log; node server.mjs out/points.log > /dev/null & S=$!
  xcrun simctl uninstall $D $ID; xcrun simctl install $D "$1" || exit 1; xcrun simctl privacy $D grant location $ID; xcrun simctl launch $D $ID -edges $edges
  shoot(){ for i in $(seq 90); do grep -q "$1" out/points.log 2>/dev/null && break; sleep 1; done; sleep 2; xcrun simctl io $D screenshot out/look-$2-$edges.png; }
  shoot '"door"' door; shoot '"route ' route; shoot '"full map' full; shoot '"scrolled"' list
  grep '"log"' out/points.log; kill $S; sleep 2
done
