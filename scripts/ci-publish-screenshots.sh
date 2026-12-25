#!/usr/bin/env bash
# Puts a run's pictures on the ui-screenshots branch, in the folder <label> (main, pr-82). CI only
# (.github/workflows/screens.yml); scripts/get-screenshots.sh fetches them.
#
#   scripts/ci-publish-screenshots.sh <folder of pictures> <label> <all|some>
#
# "all" replaces each device's pictures; "some" (a run of a few screens) only the ones it took. A device this run has no
# pictures of keeps its old ones. <device>-info.txt says which commit a device's pictures show, and what went wrong.
# The branch is always one commit with no parent, holding only the latest pictures, so it never grows. It is the only
# branch this ever writes. Folders of closed pull requests are left out of the new commit.
set -euo pipefail
pictures=$1 label=$2 which=$3
branch=ui-screenshots
repo=$(git rev-parse --absolute-git-dir)
[[ "$label" =~ ^(main|pr-[0-9]+)$ ]] || { echo "Not a label: $label" >&2; exit 2; }
shopt -s nullglob
all=("$pictures"/*.jpg)
[ "${#all[@]}" -gt 0 ] || [ -s "$pictures/iphone-problems.txt" ] || [ -s "$pictures/ipad-problems.txt" ] ||
  { echo "Nothing to publish"; exit 0; }
source="commit ${SHOT_COMMIT:-?}, $(date -u +'%Y-%m-%d %H:%M') UTC, https://github.com/$GITHUB_REPOSITORY/actions/runs/${GITHUB_RUN_ID:-}"

is_open() { [ "$(gh api "repos/$GITHUB_REPOSITORY/pulls/$1" --jq .state)" != closed ]; }

for try in 1 2 3 4 5 6; do
  before=$(mktemp -d) after=$(mktemp -d)   # the branch as it is, and as it will be
  old=$(git ls-remote origin "refs/heads/$branch" | cut -f1)
  if [ -n "$old" ]; then
    git fetch --quiet origin "$old" || continue   # replaced a moment ago: look again
    git archive "$old" | tar -x -C "$before"
  fi
  # The other folders stay as they are.
  for folder in "$before"/main "$before"/pr-*; do
    name=${folder##*/}
    [ -d "$folder" ] && [ "$name" != "$label" ] || continue
    if [ "$name" = main ] || is_open "${name#pr-}"; then cp -R "$folder" "$after/"; fi
  done
  mkdir "$after/$label"
  for device in iphone ipad; do
    ours=("$pictures/$device"-*.jpg) theirs=("$before/$label/$device"-*) info="$after/$label/$device-info.txt"
    if [ "${#theirs[@]}" -gt 0 ] && { [ "${#ours[@]}" -eq 0 ] || [ "$which" = some ]; }; then
      cp "${theirs[@]}" "$after/$label/"
    fi
    if [ "${#ours[@]}" -eq 0 ]; then
      if [ -s "$pictures/$device-problems.txt" ]; then echo "No new pictures: $source" >> "$info"; fi
    else
      cp "${ours[@]}" "$after/$label/"
      if [ "$which" = all ]; then echo "$source" > "$info"; else echo "Only ${ours[*]##*/}: $source" >> "$info"; fi
    fi
    if [ -s "$pictures/$device-problems.txt" ]; then sed 's/^/PROBLEM /' "$pictures/$device-problems.txt" >> "$info"; fi
    if [ -s "$pictures/$device-notes.txt" ]; then sed 's/^/NOTE /' "$pictures/$device-notes.txt" >> "$info"; fi
  done
  echo "The latest simulator pictures of main and of each open pull request, replaced by CI. How to use them: docs/SCREENSHOTS.md on main." \
    > "$after/README.md"

  export GIT_INDEX_FILE="$after.index"
  (cd "$after" && git --git-dir="$repo" --work-tree=. add --all --force .)
  commit=$(git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit-tree "$(git write-tree)" -m "Simulator pictures: $label")
  unset GIT_INDEX_FILE
  # Another run may have published since: then the lease fails, and we start again from its pictures.
  if git push --quiet --force-with-lease="refs/heads/$branch:$old" origin "$commit:refs/heads/$branch"; then
    echo "${#all[@]} pictures in https://github.com/$GITHUB_REPOSITORY/tree/$branch/$label"
    exit 0
  fi
  sleep $((try * 5))
done
echo "Couldn't publish the pictures" >&2
exit 1
