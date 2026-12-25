#!/usr/bin/env bash
# Opens the app on an iPhone or iPad simulator, goes to each screen in the list below, and saves its pictures. Fails if
# the app isn't running any more once a picture is taken (it crashed). CI runs this (.github/workflows/screens.yml) and
# puts the pictures on the ui-screenshots branch; it works on any Mac. docs/SCREENSHOTS.md is the how-to.
#
#   scripts/ci-screenshots.sh <LocalGames.app, a Debug build for the simulator> <output folder> <iphone|ipad> [pattern]
#
# With a pattern (an extended regular expression), only the screens whose name matches it: 'racing|home'.
set -uo pipefail
app=$1 out=$2 device=$3 only=${4:-.}
bundle=com.jmb.ktg
mkdir -p "$out"

# <name>=<-LGDebugScreen value> <picture>...
# A picture is the seconds after launch to take it at, then "=<what it shows>" when a screen gets more than one.
# watch: plays the whole table, this phone's seat too, always from the same start. over: is the results of a match.
screens=(
  "intro=intro 10"
  "home=- 10"
  "profile=profile 10"
  "host=host 10"
  "join=join 10"
  "game-page=detail:racing 10"
  "computer-setup=computer:racing 10"
  "lobby=friends:party-board 10"

  "racing=watch:racing 9=vote 48=race"
  "splat-pack=watch:splat-pack 14"
  "party-board=watch:party-board 8=board 28=minigame"
  "bumper=watch:bumper 9"
  "baseball=watch:baseball 10=early 24=later"
  "football=watch:football 15"
  "chess=watch:chess 28"
  "memory-match=watch:memory-match 24"
  "sketch=watch:sketch 16=drawing 46=guessing"
  "who-said-it=watch:who-said-it 8=writing 18=guessing 29=reveal"

  "racing-over=over:racing 22"
  "splat-pack-over=over:splat-pack 22"
  "party-board-over=over:party-board 22"
  "bumper-over=over:bumper 22"
  "baseball-over=over:baseball 22"
  "football-over=over:football 22"
  "chess-over=over:chess 30"
  "memory-match-over=over:memory-match 15"
  "sketch-over=over:sketch 15"
  "who-said-it-over=over:who-said-it 15"
)

case "$device" in
  iphone) model='iPhone \d+ Pro$' ;;
  ipad) model='iPad Pro 13-inch' ;;
  *) echo "iphone or ipad, not '$device'" >&2; exit 2 ;;
esac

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

read -r udid name <<<"$(device_for "$model")"
if [ -z "$udid" ]; then
  echo "No simulator matches '$model'. This Mac has:" >&2; xcrun simctl list devices available >&2
  exit 1
fi
echo "== $name"
xcrun simctl boot "$udid" 2>/dev/null
xcrun simctl bootstatus "$udid" -b >/dev/null || { echo "$name didn't start" >&2; exit 1; }
xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 \
  --wifiBars 3 --cellularBars 4 2>/dev/null
xcrun simctl install "$udid" "$app" || { echo "The app didn't install" >&2; exit 1; }

failed=0 taken=0
snap() {   # $1 the picture's name, $2 the app's process
  local picture="$out/$device-$1"
  xcrun simctl io "$udid" screenshot --type=png "$picture.png" >/dev/null 2>&1
  # A simulator's apps are ordinary processes on the Mac. Checked after the picture, so it is a picture of the app.
  if ! [[ "$2" =~ ^[0-9]+$ ]] || ! kill -0 "$2" 2>/dev/null; then
    echo "CRASHED $1"; failed=1
  fi
  # Sharp enough to read, small enough that a set of them is a few megabytes.
  if sips -Z 1300 -s format jpeg -s formatOptions 65 "$picture.png" --out "$picture.jpg" >/dev/null 2>&1; then
    rm -f "$picture.png"
    taken=$((taken + 1))
    echo "   $1 $(stat -f %z "$picture.jpg") bytes"
  else
    echo "No picture of $1" >&2; failed=1
  fi
}

for entry in "${screens[@]}"; do
  screen=${entry%%=*}
  [[ "$screen" =~ $only ]] || continue
  read -r target shots <<<"${entry#*=}"
  [ "$target" = - ] && target=   # Home, where the app opens anyway
  # The intro and the name sheet count as seen, so each launch goes straight to its screen.
  launched=$(xcrun simctl launch --terminate-running-process "$udid" "$bundle" \
    -LocalGames.profileConfirmed YES -LocalGames.introSeenVersion 99 -LGDebugRaceTrack 0 \
    ${target:+-LGDebugScreen "$target"} 2>&1)
  started=$SECONDS
  for shot in $shots; do
    wait=$((started + ${shot%%=*} - SECONDS))
    [ "$wait" -gt 0 ] && sleep "$wait"
    case "$shot" in
      *=*) snap "$screen-${shot#*=}" "${launched##*: }" ;;
      *) snap "$screen" "${launched##*: }" ;;
    esac
  done
done
xcrun simctl shutdown "$udid"

if [ "$taken" -eq 0 ]; then echo "No pictures taken: does '$only' match a screen?" >&2; failed=1; fi
if [ "$failed" -ne 0 ]; then
  # What the crash reports say, if there are any.
  for report in "$HOME"/Library/Logs/DiagnosticReports/LocalGames*.ips; do
    [ -e "$report" ] && cp "$report" "$out/"
  done
fi
echo "$taken pictures, $(du -sh "$out" | cut -f1)"
exit "$failed"
