#!/usr/bin/env bash
# Fetches the simulator pictures CI took (docs/SCREENSHOTS.md). Works anywhere git does; no Mac needed.
#
#   scripts/get-screenshots.sh         lists what there is, and which commit it shows
#   scripts/get-screenshots.sh main    main's pictures, into a new folder in screenshots/ (it prints which)
#   scripts/get-screenshots.sh pr-82   a pull request's
set -euo pipefail
cd "$(dirname "$0")/.."
git fetch --quiet origin ui-screenshots
latest=$(git rev-parse FETCH_HEAD)
if [ $# -eq 0 ]; then
  for info in $(git ls-tree -r --name-only "$latest" | grep -- '-info.txt$'); do
    echo "${info%-info.txt}"; git show "$latest:$info" | sed 's/^/  /'
  done
  exit 0
fi
label=$1
git cat-file -e "$latest:$label" 2>/dev/null || { echo "No pictures for $label" >&2; exit 1; }
out="screenshots/$label-${latest:0:8}"   # a folder for each set, so an older one stays to compare with
mkdir -p "$out"
git archive "$latest:$label" | tar -x -C "$out"
ls "$out"
tail -n +1 "$out"/*-info.txt
echo "In $out"
