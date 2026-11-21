#!/usr/bin/env bash
# Copies Spoon Ball playtest recordings off an iPhone into playtests/ (git-ignored). See TESTING.md,
# "Playtesting Spoon Ball on a phone".
#
#   scripts/pull-playtests.sh              the first paired iPhone that is reachable (cable or Wi-Fi)
#   scripts/pull-playtests.sh <device>     a UDID, name or identifier from `xcrun devicectl list devices`
#
# The recordings live in the app's container at Documents/Playtests (test builds only write them). Files already in
# playtests/ are kept; new ones are added, and their names are printed. Then read one with
#   python3 scripts/summarize-playtest.py playtests/<file>.jsonl
set -euo pipefail
cd "$(dirname "$0")/.."

bundle=com.jmb.ktg
source_dir=Documents/Playtests
device="${1:-${DEVICE:-}}"

if [ -z "$device" ]; then
  list=$(mktemp)
  xcrun devicectl list devices --json-output "$list" >/dev/null
  device=$(python3 - "$list" <<'PY'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
def info(d):
    p = d.get("properties", {})
    hw = p.get("hardware") or d.get("hardwareProperties", {})
    conn = p.get("connection") or d.get("connectionProperties", {})
    return hw, conn
ranked = []
for d in devices:
    hw, conn = info(d)
    if hw.get("deviceType") != "iPhone" or hw.get("reality", "physical") != "physical":
        continue
    if conn.get("pairingState") != "paired":
        continue
    state = conn.get("state") or conn.get("tunnelState") or ""
    if state == "unavailable":
        continue
    ranked.append((0 if state == "connected" else 1, hw.get("udid") or d.get("identifier")))
if not ranked:
    sys.exit("No paired iPhone is reachable. Plug it in (or put it on the same Wi-Fi) and unlock it.")
print(sorted(ranked)[0][1])
PY
)
fi

echo "Looking in $source_dir on $device" >&2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"; rm -f "${list:-}"' EXIT
if ! xcrun devicectl device info files --device "$device" --domain-type appDataContainer \
     --domain-identifier "$bundle" --subdirectory "$source_dir" --json-output "$tmp/files.json" >/dev/null 2>&1; then
  echo "No recordings on the phone yet (play a Spoon Ball match on a test build first)." >&2
  exit 1
fi

# Each recording not already here at the same size.
mkdir -p playtests
names=$(python3 - "$tmp/files.json" <<'PY'
import json, os, sys
for f in json.load(open(sys.argv[1]))["result"].get("files", []):
    name = f.get("relativePath") or f.get("name")
    if not (name.startswith("spoonball-") and name.endswith(".jsonl")) or "/" in name:
        continue
    local = os.path.join("playtests", name)
    if os.path.exists(local) and os.path.getsize(local) == f.get("metadata", {}).get("size"):
        continue
    print(name)
PY
)

count=0
for name in $names; do
  got="$tmp/got-$name"
  xcrun devicectl device copy from --device "$device" --domain-type appDataContainer \
    --domain-identifier "$bundle" --source "$source_dir/$name" --destination "$got" >/dev/null
  # (The destination comes back as the file itself, or as a folder holding it.)
  [ -d "$got" ] && got=$(find "$got" -type f -name "$name" | head -n 1)
  mv -f "$got" "playtests/$name"
  echo "playtests/$name"
  count=$((count + 1))
done
echo "$count new or grown recording(s) in playtests/" >&2
