#!/usr/bin/env bash
# Opens the app on an iPhone or iPad simulator, goes to each screen in the list below, and saves its pictures. Fails if a
# screen doesn't open, or if the app isn't running any more once a picture is taken (it crashed). When it was the
# simulator's own graphics driver that stopped, it restarts the simulator, tries again and notes it. CI runs this
# (.github/workflows/screens.yml) and puts the pictures on the ui-screenshots branch; it works on any Mac. The how-to is
# docs/SCREENSHOTS.md.
#
#   scripts/ci-screenshots.sh <LocalGames.app, a Debug build for the simulator> <output folder> <iphone|ipad> [pattern]
#
# With a pattern (an extended regular expression), only the screens whose name matches it: 'racing|home'. With 'measure'
# or 'measure-racing' it takes no pictures: it plays those matches, each in a simulator started for it, and says how much
# memory they use as they go.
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
  "memory-match-start=play:memory-match 5"   # its first-time hint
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
# <name>=<-LGDebugScreen value> <seconds of the match to play> <graphics tier, GraphicsTier.name>
measures=(
  "measure-racing=watch:racing 120 high"
  "measure-racing-12=watch:racing 60 standard"   # what an iPhone 12 draws
  "measure-baseball=watch:baseball 120 high"
  "measure-party-board=watch:party-board 300 high"
  "measure-party-board-12=watch:party-board 170 standard"   # past three minigames
)
retries=6             # screens taken again in all, after the simulator's graphics driver stopped the app
ends_within=5100      # seconds for all of it, inside the workflow's limit, so that what is missing gets said
measures_within=360   # seconds a match being measured gets
settle=4           # seconds a match that has been stopped for its picture gets to finish loading and drawing
plays_within=300   # seconds a match gets to reach its next picture: racing has run at a sixth of its speed there
opens_within=150   # seconds a screen gets to open: CI's simulators can be very slow, and a stuck app never opens it

case "$device" in
  iphone) model='iPhone \d+ Pro$' ;;
  ipad) model='iPad Pro 13-inch' ;;
  *) echo "iphone or ipad, not '$device'" >&2; exit 2 ;;
esac

here=$(cd "$(dirname "$0")" && pwd)
reports="$HOME/Library/Logs/DiagnosticReports"
work=$(mktemp -d)
memory="$work/memory"; : > "$memory"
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

# Starts the simulator, ready for pictures.
start() {
  xcrun simctl boot "$udid" 2>/dev/null
  xcrun simctl bootstatus "$udid" -b >/dev/null || { problem "$name didn't start"; return 1; }
  xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 \
    --wifiBars 3 --cellularBars 4 2>/dev/null
  # A new simulator's keyboard opens with a tip about sliding from letter to letter.
  xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
  turned=no
}

# Stops it, starts it again, and turns it the way it was.
restart() {
  local was=$turned
  xcrun simctl shutdown "$udid"
  start || return 1
  if [ "$was" = yes ]; then turn landscapeLeft; turned=yes; fi
}

# Landscape games on an iPad: the app never turns an iPad, so the simulator is turned (Xcode 27 can; older ones can't).
turn() {   # landscapeLeft or portrait
  xcrun devicectl device orientation set --device "$udid" "$1" > "$work/turn.log" 2>&1 ||
    note "The iPad didn't turn to $1, so games played sideways may be held upright: $(tail -1 "$work/turn.log")"
  sleep 3
}

start || exit 1
xcrun simctl install "$udid" "$app" || { problem "The app didn't install"; exit 1; }
python3 -I "$here/ci-memory.py" watch "$memory" & watcher=$!
trap 'kill "$watcher" 2>/dev/null' EXIT

taken=0
landscape='^watch:(racing|splat-pack|bumper|baseball|football)$'   # the games played sideways

# A simulator's apps are ordinary processes on the Mac.
running() { [[ "$1" =~ ^[0-9]+$ ]] && kill -0 "$1" 2>/dev/null; }

# The app stopped: $1 says when. A problem, unless its crash report says that the simulator's own graphics driver lost the
# process it draws in, and there is a try left. That happens on CI's Macs in any 3D game now and then: the Mac's graphics
# stop taking the simulator's work after errors ("SubmissionsIgnored" in SimMetalHost's own report). None of that is on a
# phone. Returns 3 to try again.
crashed() {
  local report="" waited=0
  # macOS takes a moment to write the report.
  while [ -z "$report" ] && [ "$waited" -lt 30 ]; do
    sleep 2; waited=$((waited + 2))
    report=$(find "$reports" -name 'LocalGames*.ips' -newer "$work/launched" \
      -exec grep -lE "\"pid\" *: *$pid[,}]" {} + 2>/dev/null | head -1)
  done
  echo "   $(python3 -I "$here/ci-memory.py" since "$memory" "$launched_at")" >&2
  if [ -n "$report" ]; then
    sleep 1   # for all of it
    cp "$report" "$out/"
    python3 -I "$here/ci-crash-report.py" "$report" >&2
    # The process the simulator draws in, if it crashed too, or what macOS stopped for want of memory: that may say why.
    find "$reports" -name 'SimMetalHost*.ips' -newer "$work/launched" \
      -exec cp {} "$out/" \; -exec python3 -I "$here/ci-crash-report.py" {} \; >&2 2>/dev/null
    find /Library/Logs/DiagnosticReports -name 'JetsamEvent*' -newer "$work/launched" >&2 2>/dev/null
    if [ "$tries" -gt 0 ] && [ "$retries" -gt 0 ] && grep -q MTLSimulator_encountered_XPC_error "$report"; then
      note "$1, because the simulator's graphics driver stopped: tried again"
      return 3
    fi
  fi
  problem "$1"
  xcrun simctl spawn "$udid" log show --last 1m --style compact \
    --predicate 'process == "LocalGames" AND (messageType == error OR messageType == fault)' 2>/dev/null |
    grep -v 'compose failure' | tail -15 | cut -c1-400
  return 1
}

# The app runs but got no further: $1 says where. A problem, and what every one of its threads is doing.
stuck() {
  problem "$1"
  sample "$pid" 2 -mayDie -file "$work/sample.txt" >/dev/null 2>&1 &&
    sed -n '/^Call graph/,/^Total number/p' "$work/sample.txt" | cut -c1-220 | head -250 >&2
  echo "   $(uptime)" >&2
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
  running "$2" || { crashed "$1: the app crashed"; return; }
  # Sharp enough to read, small enough that a set of them is a few megabytes.
  if sips -Z 1300 -s format jpeg -s formatOptions 65 "$work/$1.png" --out "$picture" >/dev/null 2>&1; then
    taken=$((taken + 1))
    echo "   $1, $(clock) s in ($((SECONDS - launch)) s after launch), $(stat -f %z "$picture") bytes, memory" \
      "$(python3 -I "$here/ci-memory.py" since "$memory" "$launched_at")"
  else
    problem "$1: no picture"
  fi
}

# Opens $target for the screen named $1, a match standing still at the moments $2. Any more arguments go to the app.
# Leaves the app's process in $pid. Not 0: it didn't open.
launch() {
  local screen=$1 holds=$2 launched
  shift 2
  ready=$(mktemp "$work/ready.XXXXXX")   # the app writes to it once the screen is open
  # The intro and the name sheet count as seen, so each launch goes straight to its screen.
  # A match stands still at each of its pictures' moments (KTG_DEBUG_HOLD) until the picture is taken.
  touch "$work/launched"
  launched=$(SIMCTL_CHILD_KTG_DEBUG_READY="$ready" SIMCTL_CHILD_KTG_DEBUG_HOLD="$holds" \
    xcrun simctl launch --terminate-running-process "$udid" "$bundle" \
    -LocalGames.profileConfirmed YES -LocalGames.introSeenVersion 99 -LGDebugRaceTrack 0 -LGDebugScreen "$target" "$@" 2>&1)
  pid=${launched##*: } launch=$SECONDS launched_at=$(date +%s)
  while [ ! -s "$ready" ] && running "$pid" && [ $((SECONDS - launch)) -lt "$opens_within" ]; do sleep 1; done
  if [ ! -s "$ready" ]; then
    if running "$pid"; then
      stuck "$screen: didn't open in $opens_within seconds"
      return 1
    fi
    crashed "$screen: crashed while opening ($launched)"
    return
  fi
  opened=$SECONDS
}

# Opens the screen named $1, $target, and takes its pictures, $shots. Not 0: it stopped before the last one (3: try again).
visit() {
  local screen=$1 waiting from shot at name holds=
  for shot in $shots; do holds="$holds ${shot%%=*}"; done
  launch "$screen" "$holds" || return
  for shot in $shots; do
    at=${shot%%=*} name=$screen
    case "$shot" in *=*) name="$screen-${shot#*=}" ;; esac
    waiting=$SECONDS from=$(clock)
    while [ "$(clock)" -lt "$at" ] && running "$pid" && [ $((SECONDS - waiting)) -lt "$plays_within" ]; do
      sleep 0.5
    done
    # Slow is a note, below. Stuck is a problem.
    if running "$pid"; then
      [ "$(clock)" -ge "$at" ] || [ "$(clock)" -gt "$from" ] || stuck "$name: stuck $from seconds in"
      case "$target" in watch:*) sleep "$settle" ;; esac
    fi
    snap "$name" "$pid" || return
    [ "$(clock)" -eq "$at" ] || case "$target" in
      watch:*) note "$name shows the match $(clock) seconds in, not $at" ;;
    esac
    : > "$ready.$at"
  done
}

# Plays the match named $1, $target, for $2 seconds of play on the graphics tier $3, in a simulator started for it, and says
# how much memory it uses every 20 seconds.
measure() {
  local began last process
  restart || return
  if [ "$device" = ipad ] && [[ "$target" =~ $landscape ]]; then turn landscapeLeft; fi
  tries=0
  launch "$1" "" -KTGGraphicsTier "$3" || return
  began=$SECONDS last=$(date +%s)
  while [ "$(clock)" -lt "$2" ] && running "$pid" && [ $((SECONDS - began)) -lt "$measures_within" ]; do
    sleep 20
    echo "   $1, $(clock) s in: $(python3 -I "$here/ci-memory.py" since "$memory" "$last")"
    last=$(date +%s)
  done
  running "$pid" || { crashed "$1: the app crashed $(clock) seconds in"; return; }
  echo "   $1, all of it: $(python3 -I "$here/ci-memory.py" since "$memory" "$launched_at")"
  # The exact peaks, which a look every few seconds can miss.
  for process in "$pid" $(pgrep -if simmetalhost); do
    echo "   $1, $(ps -o comm= -p "$process" | sed 's|.*/||'): $(sudo -n footprint "$process" 2>/dev/null | grep -i 'phys_footprint' | tr -s ' \n\t' ' ')"
  done
  top -l 1 -o mem -n 12 -stats mem,command | tail -12 | sed 's/^/      /'   # what else is on this Mac
  taken=$((taken + 1))
}

if [[ "$only" == measure* ]]; then
  for entry in "${measures[@]}"; do
    [[ "${entry%%=*}" =~ $only ]] || continue
    read -r target seconds tier <<<"${entry#*=}"
    measure "${entry%%=*}" "$seconds" "$tier"
  done
  screens=()
fi

# Temporary: which part of drawing the people makes the simulator stop.
if [[ "$only" == trial* ]]; then
  for round in 1 2 3 4; do
    for people in as-is four still rigid; do
      for scene in tug duel pin turn; do
        [ "$SECONDS" -lt "$ends_within" ] || break 3
        target="play:party-board:$scene" tries=0
        if ! launch "trial" "" -KTGPeople "$people"; then echo "TRIAL $people $scene $round: stopped while opening"; restart; continue; fi
        while [ "$(clock)" -lt 15 ] && running "$pid"; do sleep 1; done
        if running "$pid"; then
          echo "TRIAL $people $scene $round: fine, opened after $((opened - launch)) s"; taken=$((taken + 1))
        else
          echo "TRIAL $people $scene $round: STOPPED, $(clock) s in, opened after $((opened - launch)) s"; restart
        fi
      done
    done
  done
  screens=()
fi

for entry in ${screens[@]+"${screens[@]}"}; do
  screen=${entry%%=*}
  [[ "$screen" =~ $only ]] || continue
  [ "$SECONDS" -lt "$ends_within" ] || { problem "Out of time before $screen: it and the screens after it have no picture"; break; }
  read -r target shots <<<"${entry#*=}"
  if [ "$device" = ipad ]; then
    if [[ "$target" =~ $landscape ]]; then
      if [ "$turned" = no ]; then turn landscapeLeft; turned=yes; fi
    elif [ "$turned" = yes ]; then
      turn portrait; turned=no
    fi
  fi
  tries=2
  visit "$screen"
  while [ $? -eq 3 ]; do
    tries=$((tries - 1)) retries=$((retries - 1))
    restart && visit "$screen"
  done
done
xcrun simctl shutdown "$udid"

[ "$taken" -gt 0 ] || problem "No pictures taken: does '$only' match a screen?"
echo "$taken pictures, $(du -sh "$out" | cut -f1)"
[ ! -s "$problems" ]
