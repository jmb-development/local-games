#!/usr/bin/env bash
# Opens the app on an iPhone and an iPad simulator, goes to each screen and each 1.0 game, and saves a picture of
# each. Fails if the app isn't running any more once the picture is taken (it crashed). CI runs this on every pull
# request (.github/workflows/tests.yml) and keeps the pictures with the run for a few days; it works on any Mac.
#
#   scripts/ci-screenshots.sh <LocalGames.app, a Debug build for the simulator> <output folder> [iphone|ipad]
#
# Each screen is opened with the DEBUG launch argument -LGDebugScreen (HomeView.openDebugScreen): play:<id> starts a
# match against the computer. Sketch and Who Said It? have no computer players, so they show only their lobby.
set -uo pipefail
app=$1 out=$2 only=${3:-}
bundle=com.jmb.ktg
settle=10   # seconds a screen gets to load before its picture, unless the list below gives it its own
mkdir -p "$out"

# <name>=<screen> [seconds]
screens=(
  "intro=intro"
  "home="
  "profile=profile"
  "join=join"
  "lobby=lobby:party-board"
  "racing=play:racing 50"           # 30 s of picking a track and a kart, then the countdown
  "splat-pack=play:splat-pack 20"   # 12 s of picking a perk; much later is the next pick
  "party-board=play:party-board"
  "bumper=play:bumper"
  "baseball=play:baseball"
  "football=play:football"
  "chess=play:chess"
  "memory-match=play:memory-match"
  "sketch=lobby:sketch"
  "who-said-it=lobby:who-said-it"
)

# The newest available simulator whose name matches the pattern $1: its UDID, then its name.
device_for() {
  xcrun simctl list devices available -j | python3 -I -c '
import json, re, sys
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if "iOS" not in runtime: continue
    system = [int(n) for n in re.findall(r"\d+", runtime.split("iOS")[-1])]
    for d in devices:
        if re.match(sys.argv[1], d["name"]):
            found.append((system, [int(n) for n in re.findall(r"\d+", d["name"])], d["udid"], d["name"]))
if found: print(*max(found)[2:])' "$1"
}

failed=0
shoot() {   # $1 which simulator (a pattern for its name), $2 label for the files
  local udid name entry screen target wait pid launched picture
  read -r udid name <<<"$(device_for "$1")"
  if [ -z "$udid" ]; then
    echo "No simulator matches '$1'. This Mac has:" >&2; xcrun simctl list devices available >&2
    failed=1; return
  fi
  echo "== $name"
  xcrun simctl boot "$udid" 2>/dev/null
  xcrun simctl bootstatus "$udid" -b >/dev/null || { echo "$name didn't start" >&2; failed=1; return; }
  xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 \
    --wifiBars 3 --cellularBars 4 2>/dev/null
  xcrun simctl install "$udid" "$app" || { echo "The app didn't install" >&2; failed=1; return; }
  for entry in "${screens[@]}"; do
    screen=${entry%%=*} picture="$out/$2-${entry%%=*}"
    read -r target wait <<<"${entry#*=}"
    # The intro and the name sheet count as seen, so each launch goes straight to its screen.
    # Racing is always on the first track, so its pictures can be compared.
    launched=$(xcrun simctl launch --terminate-running-process "$udid" "$bundle" \
      -LocalGames.profileConfirmed YES -LocalGames.introSeenVersion 99 -LGDebugRaceTrack 0 \
      ${target:+-LGDebugScreen "$target"} 2>&1)
    pid=${launched##*: }
    sleep "${wait:-$settle}"
    xcrun simctl io "$udid" screenshot --type=png "$picture.png" >/dev/null 2>&1
    # A simulator's apps are ordinary processes on the Mac. Checked after the picture, so it is a picture of the app.
    if ! [[ "$pid" =~ ^[0-9]+$ ]] || ! kill -0 "$pid" 2>/dev/null; then
      echo "CRASHED $2 $screen: $launched"; failed=1
    fi
    # Small enough that a few days of runs take little storage.
    if sips -Z 1100 -s format jpeg -s formatOptions 60 "$picture.png" --out "$picture.jpg" >/dev/null 2>&1; then
      rm -f "$picture.png"
      # Width, height and bytes: a blank screen's picture is far smaller than the rest.
      echo "   $2 $screen $(sips -g pixelWidth -g pixelHeight "$picture.jpg" | awk '/pixel/ {printf "%s ", $2}')$(stat -f %z "$picture.jpg")"
    else
      echo "No picture of $2 $screen" >&2; failed=1
    fi
  done
  xcrun simctl shutdown "$udid"
}

[ "$only" = ipad ] || shoot 'iPhone \d+ Pro$' iphone
[ "$only" = iphone ] || shoot 'iPad Pro 13-inch' ipad
if [ "$failed" -ne 0 ]; then
  # What the crash reports say, if there are any.
  for report in "$HOME"/Library/Logs/DiagnosticReports/LocalGames*.ips; do
    [ -e "$report" ] && cp "$report" "$out/"
  done
fi
du -sh "$out"
exit "$failed"
