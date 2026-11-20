#!/usr/bin/env bash
# Takes simulator screenshots of KTG on an iPad Pro 13-inch and an iPhone (CI, see .github/workflows/ios-build.yml).
# Usage: scripts/ci-screenshots.sh <path to LocalGames.app (Debug, simulator)> <output folder>
# Uses the DEBUG launch argument -LGDebugScreen (HomeView.openDebugScreen) to open each screen.
set -uo pipefail
APP="$1"; OUT="$2"
BUNDLE=com.jmb.ktg
mkdir -p "$OUT"

# Screens: name=launch arguments. play:<id> starts a vs-computer match; call games have no computer players, so
# they show their lobby.
SCREENS=(
  "home="
  "lobby=-LGDebugScreen lobby:party-board"
  "racing=-LGDebugScreen play:racing"
  "football=-LGDebugScreen play:football"
  "party-board=-LGDebugScreen play:party-board"
  "splat-pack=-LGDebugScreen play:splat-pack"
  "bumper=-LGDebugScreen play:bumper"
  "baseball=-LGDebugScreen play:baseball"
  "who-said-it=-LGDebugScreen lobby:who-said-it"
  "sketch=-LGDebugScreen lobby:sketch"
  "chess=-LGDebugScreen play:chess"
  "memory-match=-LGDebugScreen play:memory-match"
  "profile=-LGDebugScreen profile"
)

device_for() {   # newest available simulator whose name starts with $1
  xcrun simctl list devices available -j | python3 -c "
import json,sys,re
want=sys.argv[1]
best=None
for rt,devs in json.load(sys.stdin)['devices'].items():
    if 'iOS' not in rt: continue
    v=tuple(int(x) for x in re.findall(r'\d+',rt.split('iOS')[-1]))
    for d in devs:
        if d['name'].startswith(want) and (best is None or v>best[0]): best=(v,d['udid'],d['name'])
print(best[1] if best else '')
print(best[2] if best else '', file=sys.stderr)" "$1"
}

shoot() {   # $1 device-name prefix, $2 label, $3 orientation (portrait|landscape)
  local udid; udid=$(device_for "$1")
  if [ -z "$udid" ]; then echo "No simulator named $1*"; return; fi
  xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" -b
  xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 \
    --wifiBars 3 --cellularBars 4 2>/dev/null || true
  xcrun simctl install "$udid" "$APP"
  for entry in "${SCREENS[@]}"; do
    local name="${entry%%=*}" args="${entry#*=}"
    xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null
    # -LocalGames.profileConfirmed YES skips the first-launch name sheet (argument-domain user default).
    # shellcheck disable=SC2086
    xcrun simctl launch "$udid" "$BUNDLE" -LocalGames.profileConfirmed YES $args >/dev/null
    sleep 9
    xcrun simctl io "$udid" screenshot "$OUT/$2-$name.png" >/dev/null 2>&1 && echo "shot $2-$name"
  done
  xcrun simctl shutdown "$udid"
}

shoot "iPad Pro 13-inch" ipad13
shoot "iPhone 17 Pro" iphone
ls -la "$OUT"
