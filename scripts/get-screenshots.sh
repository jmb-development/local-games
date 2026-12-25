#!/usr/bin/env bash
# Fetches the simulator pictures CI took (docs/SCREENSHOTS.md). Works anywhere git does; no Mac needed.
#
#   scripts/get-screenshots.sh                 lists what there is
#   scripts/get-screenshots.sh main            main's pictures, into screenshots/main
#   scripts/get-screenshots.sh pr-82 [folder]  a pull request's, into screenshots/pr-82 or your folder
set -euo pipefail
cd "$(dirname "$0")/.."
git fetch --quiet --depth 1 origin ui-screenshots
latest=$(git rev-parse FETCH_HEAD)
if [ $# -eq 0 ]; then
  for label in $(git ls-tree -d --name-only "$latest"); do echo "$label: $(git show "$latest:$label/info.txt")"; done
  exit 0
fi
label=$1 out=${2:-screenshots/$1}
git cat-file -e "$latest:$label" 2>/dev/null || { echo "No pictures for $label" >&2; exit 1; }
rm -f "$out"/iphone-*.jpg "$out"/ipad-*.jpg
mkdir -p "$out"
git archive "$latest:$label" | tar -x -C "$out"
cat "$out/info.txt"
ls "$out"
