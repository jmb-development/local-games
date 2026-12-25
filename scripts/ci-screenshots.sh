#!/usr/bin/env bash
# Opens the app on an iPhone or iPad simulator, goes to each screen in the list below, and saves its pictures. Fails if a
# screen doesn't open, or if the app isn't running any more once a picture is taken (it crashed). CI runs this (.github/workflows/screens.yml) and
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
# A picture is the seconds after the screen has opened to take it at, then "=<what it shows>" when a screen gets more
# than one. watch: plays the whole table, this phone's seat too, always from the same start. over: is a match's results.
screens=(
  "intro=intro 6"
  "home=home 6"
  "profile=profile 6"
  "host=host 6"
  "join=join 6"
  "game-page=detail:racing 6"
  "computer-setup=computer:racing 6"
  "lobby=friends:party-board 6"

  "racing=watch:racing 6=vote 45=race"
  "splat-pack=watch:splat-pack 11"
  "party-board=watch:party-board 12=board 26=minigame"
  "bumper=watch:bumper 10"
  "baseball=watch:baseball 12=early 27=later"
  "football=watch:football 12"
  "chess=watch:chess 25"
  "memory-match=watch:memory-match 22"
  "sketch=watch:sketch 13=drawing 43=guessing"
  "who-said-it=watch:who-said-it 6=writing 16=guessing 27=reveal"

  "racing-over=over:racing 6"
  "splat-pack-over=over:splat-pack 6"
  "party-board-over=over:party-board 6"
  "bumper-over=over:bumper 6"
  "baseball-over=over:baseball 6"
  "football-over=over:football 6"
  "chess-over=over:chess 6"
  "memory-match-over=over:memory-match 6"
  "sketch-over=over:sketch 6"
  "who-said-it-over=over:who-said-it 6"
)
opens_within=150   # seconds a screen gets to open: CI's simulators can be very slow, and a stuck app never opens it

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

taken=0
problems="$out/$device-problems.txt"   # published with the pictures
problem() { echo "$1" | tee -a "$problems" >&2; }
work=$(mktemp -d)

# A simulator's apps are ordinary processes on the Mac.
running() { [[ "$1" =~ ^[0-9]+$ ]] && kill -0 "$1" 2>/dev/null; }

snap() {   # $1 the picture's name, $2 the app's process
  local picture="$out/$device-$1.jpg"
  xcrun simctl io "$udid" screenshot --type=png "$work/$1.png" >/dev/null 2>&1
  # Checked after the picture, so it is a picture of the app.
  running "$2" || problem "$1: the app crashed"
  # Sharp enough to read, small enough that a set of them is a few megabytes.
  if sips -Z 1300 -s format jpeg -s formatOptions 65 "$work/$1.png" --out "$picture" >/dev/null 2>&1; then
    taken=$((taken + 1))
    echo "   $1, $((SECONDS - opened)) s after it opened, $(stat -f %z "$picture") bytes"
  else
    problem "$1: no picture"
  fi
}

for entry in "${screens[@]}"; do
  screen=${entry%%=*}
  [[ "$screen" =~ $only ]] || continue
  read -r target shots <<<"${entry#*=}"
  ready="$work/$screen.ready"   # the app writes it once the screen is open
  # The intro and the name sheet count as seen, so each launch goes straight to its screen.
  launched=$(SIMCTL_CHILD_KTG_DEBUG_READY="$ready" xcrun simctl launch --terminate-running-process "$udid" "$bundle" \
    -LocalGames.profileConfirmed YES -LocalGames.introSeenVersion 99 -LGDebugRaceTrack 0 -LGDebugScreen "$target" 2>&1)
  pid=${launched##*: } launch=$SECONDS
  while [ ! -s "$ready" ] && running "$pid" && [ $((SECONDS - launch)) -lt "$opens_within" ]; do sleep 1; done
  if [ ! -s "$ready" ]; then
    if running "$pid"; then
      problem "$screen: didn't open in $opens_within seconds"
    else
      problem "$screen: crashed while opening ($launched)"
    fi
    continue
  fi
  opened=$SECONDS
  for shot in $shots; do
    wait=$((opened + ${shot%%=*} - SECONDS))
    [ "$wait" -gt 0 ] && sleep "$wait"
    case "$shot" in
      *=*) snap "$screen-${shot#*=}" "$pid" ;;
      *) snap "$screen" "$pid" ;;
    esac
  done
done
xcrun simctl shutdown "$udid"

[ "$taken" -gt 0 ] || problem "No pictures taken: does '$only' match a screen?"
if [ -s "$problems" ]; then
  # What the crash reports say, if there are any.
  for report in "$HOME"/Library/Logs/DiagnosticReports/LocalGames*.ips; do
    [ -e "$report" ] && cp "$report" "$out/"
  done
fi
echo "$taken pictures, $(du -sh "$out" | cut -f1)"
[ ! -s "$problems" ]
