#!/usr/bin/env bash
# Opens the app on an iPhone or iPad simulator, goes to each screen in the list below, and saves its pictures. Fails if a
# screen doesn't open, or if the app isn't running any more once a picture is taken (it crashed). CI runs this
# (.github/workflows/screens.yml) and puts the pictures on the ui-screenshots branch; it works on any Mac. The how-to is
# docs/SCREENSHOTS.md.
#
#   scripts/ci-screenshots.sh <LocalGames.app, a Debug build for the simulator> <output folder> <iphone|ipad> [pattern]
#
# With a pattern (an extended regular expression), only the screens whose name matches it: 'racing|home'.
set -uo pipefail
app=$1 out=$2 device=$3 only=${4:-.}
bundle=com.jmb.ktg
mkdir -p "$out"

# <name>=<-LGDebugScreen value> <picture>...
# A picture is the seconds after the screen has opened to take it at (for watch:, the seconds the match has been played;
# for play:party-board:<moment>, the seconds its 3D scene has been there),
# then "=<what it shows>" when a screen gets more than one. watch: plays the whole table, this phone's seat too, always
# from the same start. over: is a match's results.
screens=(
  "intro=intro 6"
  "home=home 6"
  "profile=profile 20"   # its 3D player is slow to load
  "host=host 6"
  "join=join 6"
  "game-page=detail:racing 6"
  "computer-setup=computer:racing 6"
  "lobby=friends:party-board 6"
  "tiny-people=tiny-people 25"   # the characters, up close; 3D, so slow to load
  "tiny-hair=tiny-hair 25"
  "tiny-poses=tiny-poses 25"

  "racing=watch:racing 6=vote 40=race"
  "splat-pack=watch:splat-pack 11"
  "bumper=watch:bumper 10"
  "baseball=watch:baseball 12=early 27=later"
  "football=watch:football 12"
  "party-board=watch:party-board 12=board 48=minigame"
  "placemat-turn=play:party-board:turn 5"
  "placemat-garden=play:party-board:garden 5"
  "placemat-hose=play:party-board:hose 2"
  "placemat-shop=play:party-board:shop 5"
  "placemat-cookout=play:party-board:cookout 5"
  "placemat-flare=play:party-board:flare 2"
  "placemat-duel=play:party-board:duel 1"
  "placemat-pan=play:party-board:pan 4"
  "placemat-peas=play:party-board:peas 5"
  "placemat-tug=play:party-board:tug 4"
  "placemat-laps=play:party-board:laps 4"
  "placemat-icing=play:party-board:icing 6"
  "placemat-kickoff=play:party-board:kickoff 3"
  "placemat-pin=play:party-board:pin 2"
  "placemat-cake=play:party-board:cake 2"
  "placemat-bonus=play:party-board:bonus 3"
  "placemat-finale=play:party-board:finale 4"
  "chess=watch:chess 25"
  "memory-match=watch:memory-match 22"
  "sketch=watch:sketch 13=drawing 43=guessing"
  "who-said-it=watch:who-said-it 6=writing 16=guessing 27=reveal"

  "racing-over=over:racing 12"
  "splat-pack-over=over:splat-pack 12"
  "party-board-over=over:party-board 12"
  "bumper-over=over:bumper 12"
  "baseball-over=over:baseball 12"
  "football-over=over:football 12"
  "chess-over=over:chess 12"
  "memory-match-over=over:memory-match 12"
  "sketch-over=over:sketch 12"
  "who-said-it-over=over:who-said-it 12"
)
settle=4           # seconds a match that has been stopped for its picture gets to finish loading and drawing
plays_within=300   # seconds a match gets to reach its next picture: racing has run at a sixth of its speed there
opens_within=150   # seconds a screen gets to open: CI's simulators can be very slow, and a stuck app never opens it

case "$device" in
  iphone) model='iPhone \d+ Pro$' ;;
  ipad) model='iPad Pro 13-inch' ;;
  *) echo "iphone or ipad, not '$device'" >&2; exit 2 ;;
esac

work=$(mktemp -d)
problems="$out/$device-problems.txt" notes="$out/$device-notes.txt"   # published with the pictures
: > "$problems"; : > "$notes"
problem() { echo "$1" | tee -a "$problems" >&2; }   # fails the run
note() { echo "$1" | tee -a "$notes" >&2; }         # doesn't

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
  problem "No simulator matches '$model'"; echo "This Mac has:" >&2; xcrun simctl list devices available >&2
  exit 1
fi
echo "== $name"
xcrun simctl boot "$udid" 2>/dev/null
xcrun simctl bootstatus "$udid" -b >/dev/null || { problem "$name didn't start"; exit 1; }
xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 \
  --wifiBars 3 --cellularBars 4 2>/dev/null
# A new simulator's keyboard opens with a tip about sliding from letter to letter.
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
# Landscape games on an iPad: the app never turns an iPad, so the simulator is turned (Xcode 27 can; older ones can't).
turn() {   # landscapeLeft or portrait
  xcrun devicectl device orientation set --device "$udid" "$1" > "$work/turn.log" 2>&1 ||
    note "The iPad didn't turn to $1, so games played sideways may be held upright: $(tail -1 "$work/turn.log")"
  sleep 3
}
xcrun simctl install "$udid" "$app" || { problem "The app didn't install"; exit 1; }

turned=no taken=0
landscape='^watch:(racing|splat-pack|bumper|baseball|football)$'   # the games played sideways

# A simulator's apps are ordinary processes on the Mac.
running() { [[ "$1" =~ ^[0-9]+$ ]] && kill -0 "$1" 2>/dev/null; }

# A problem, and the last things the app or the simulator said about it.
crashed() {
  problem "$1"
  xcrun simctl spawn "$udid" log show --last 1m --style compact \
    --predicate 'process == "LocalGames" AND (messageType == error OR messageType == fault)' 2>/dev/null | tail -15 | cut -c1-400
}

# How many seconds in the screen is.
clock() {
  case "$target" in
    watch:*) local seconds; seconds=$(cat "$ready"); echo "${seconds:-0}" ;;
    *) echo $((SECONDS - opened)) ;;
  esac
}

snap() {   # $1 the picture's name, $2 the app's process
  local picture="$out/$device-$1.jpg"
  xcrun simctl io "$udid" screenshot --type=png "$work/$1.png" >/dev/null 2>&1
  # Checked after the picture, so it is a picture of the app.
  running "$2" || crashed "$1: the app crashed"
  # Sharp enough to read, small enough that a set of them is a few megabytes.
  if sips -Z 1300 -s format jpeg -s formatOptions 65 "$work/$1.png" --out "$picture" >/dev/null 2>&1; then
    taken=$((taken + 1))
    echo "   $1, $(clock) s in ($((SECONDS - launch)) s after launch), $(stat -f %z "$picture") bytes"
  else
    problem "$1: no picture"
  fi
}

# Opens the screen named $1, $target, and takes its pictures, $shots.
visit() {
  local screen=$1 launched pid waiting from shot at name holds=
  for shot in $shots; do holds="$holds ${shot%%=*}"; done
  ready=$(mktemp "$work/ready.XXXXXX")   # the app writes to it once the screen is open
  # The intro and the name sheet count as seen, so each launch goes straight to its screen.
  # A match stands still at each of its pictures' moments (KTG_DEBUG_HOLD) until the picture is taken.
  launched=$(SIMCTL_CHILD_KTG_DEBUG_READY="$ready" SIMCTL_CHILD_KTG_DEBUG_HOLD="$holds" \
    xcrun simctl launch --terminate-running-process "$udid" "$bundle" \
    -LocalGames.profileConfirmed YES -LocalGames.introSeenVersion 99 -LGDebugRaceTrack 0 -LGDebugScreen "$target" 2>&1)
  pid=${launched##*: } launch=$SECONDS
  while [ ! -s "$ready" ] && running "$pid" && [ $((SECONDS - launch)) -lt "$opens_within" ]; do sleep 1; done
  if [ ! -s "$ready" ]; then
    if running "$pid"; then
      problem "$screen: didn't open in $opens_within seconds"
    else
      crashed "$screen: crashed while opening ($launched)"
    fi
    return
  fi
  opened=$SECONDS
  for shot in $shots; do
    at=${shot%%=*} name=$screen
    case "$shot" in *=*) name="$screen-${shot#*=}" ;; esac
    waiting=$SECONDS from=$(clock)
    while [ "$(clock)" -lt "$at" ] && running "$pid" && [ $((SECONDS - waiting)) -lt "$plays_within" ]; do
      sleep 0.5
    done
    # Slow is a note, below. Stuck is a problem.
    [ "$(clock)" -ge "$at" ] || [ "$(clock)" -gt "$from" ] || problem "$name: stuck $from seconds in"
    case "$target" in watch:*) sleep "$settle" ;; esac
    snap "$name" "$pid"
    [ "$(clock)" -eq "$at" ] || case "$target" in
      watch:*) note "$name shows the match $(clock) seconds in, not $at" ;;
    esac
    : > "$ready.$at"
  done
}

for entry in "${screens[@]}"; do
  screen=${entry%%=*}
  [[ "$screen" =~ $only ]] || continue
  read -r target shots <<<"${entry#*=}"
  if [ "$device" = ipad ]; then
    if [[ "$target" =~ $landscape ]]; then
      if [ "$turned" = no ]; then turn landscapeLeft; turned=yes; fi
    elif [ "$turned" = yes ]; then
      turn portrait; turned=no
    fi
  fi
  visit "$screen"
done
xcrun simctl shutdown "$udid"

[ "$taken" -gt 0 ] || problem "No pictures taken: does '$only' match a screen?"
if [ -s "$problems" ]; then
  # What the crash reports say, if there are any: macOS takes a moment to write one.
  sleep 10
  for report in "$HOME"/Library/Logs/DiagnosticReports/LocalGames*.ips; do
    [ -e "$report" ] || continue
    cp "$report" "$out/"
    python3 -I "$(dirname "$0")/ci-crash-report.py" "$report"
  done
fi
echo "$taken pictures, $(du -sh "$out" | cut -f1)"
[ ! -s "$problems" ]
