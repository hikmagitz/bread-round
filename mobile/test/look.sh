#!/bin/bash
# Needs a Mac. Takes pictures on an iPhone without a home button: first a driver, then a customer.
cd "$(dirname "$0")"; ID=io.github.hikmagitz.amadrive; mkdir -p out
D=$(xcrun simctl list devices available -j | node -e 'const d=JSON.parse(require("fs").readFileSync(0)).devices;const l=Object.entries(d).filter(([k])=>k.includes("iOS-26")).sort().flatMap(([,v])=>v).filter(x=>/^iPhone 17/.test(x.name));console.error(l.at(-1).name);console.log(l.at(-1).udid)')
xcrun simctl boot $D; xcrun simctl bootstatus $D -b >/dev/null; xcrun simctl location $D start --speed=12 --interval=1 49.2300,6.9900 49.2900,7.0600 49.3500,7.1500
shoot(){ for i in $(seq 90); do grep -q "$1" out/points.log 2>/dev/null && break; sleep 1; done; sleep 1; xcrun simctl io $D screenshot out/look-$2.png; }
begin(){ rm -f out/points.log; LOADED=1 CLIENT=$1 node server.mjs out/points.log > /dev/null & S=$!; xcrun simctl uninstall $D $ID; xcrun simctl install $D "$APP" || exit 1; }
finish(){ grep '"log"' out/points.log; kill $S; sleep 2; }
APP=$1
begin ''; xcrun simctl privacy $D grant location $ID; xcrun simctl launch $D $ID
shoot '"route ' route; shoot '"full map' full; shoot '"scrolled"' list; shoot '"menu open' menu; shoot '"own map' map; shoot '"figures' figures; finish
# No permission is given here: a customer must never be asked for one.
begin 1; xcrun simctl privacy $D reset location $ID; xcrun simctl launch $D $ID
shoot '"client home' client; shoot '"frame ' frame; shoot '"client month' month; shoot '"client order' order; shoot '"outside link' outside; xcrun simctl launch $D $ID; sleep 4; xcrun simctl io $D screenshot out/look-back.png; shoot '"driver card' card; finish
