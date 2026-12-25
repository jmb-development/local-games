#!/usr/bin/env bash
# Puts a run's pictures on the ui-screenshots branch, in the folder <label> (main, pr-82). CI only
# (.github/workflows/screens.yml); scripts/get-screenshots.sh fetches them.
#
#   scripts/ci-publish-screenshots.sh <folder of pictures> <label> <all|some>
#
# "all" replaces the folder's pictures for each device in this run; "some" (a run of a few screens) only adds to them.
# The branch is always one commit with no parent, holding only the latest pictures, so it never grows. It is the only
# branch this ever writes. Folders of closed pull requests are dropped on the way.
set -euo pipefail
pictures=$1 label=$2 which=$3
branch=ui-screenshots
repo=$(git rev-parse --absolute-git-dir)
[[ "$label" =~ ^(main|pr-[0-9]+)$ ]] || { echo "Not a label: $label" >&2; exit 2; }
shopt -s nullglob
new=("$pictures"/*.jpg)
[ "${#new[@]}" -gt 0 ] || { echo "No pictures to publish"; exit 0; }

for try in 1 2 3 4 5 6; do
  tree=$(mktemp -d)
  old=$(git ls-remote origin "refs/heads/$branch" | cut -f1)
  if [ -n "$old" ]; then
    git fetch --quiet --depth 1 origin "$old"
    git archive "$old" | tar -x -C "$tree"
  fi
  for folder in "$tree"/pr-*; do
    number=${folder##*/pr-}
    [ "$label" = "pr-$number" ] && continue
    [ "$(gh api "repos/$GITHUB_REPOSITORY/pulls/$number" --jq .state)" = closed ] && rm -rf "$folder"
  done
  mkdir -p "$tree/$label"
  if [ "$which" = all ]; then
    for device in iphone ipad; do
      ours=("$pictures/$device"-*.jpg)
      if [ "${#ours[@]}" -gt 0 ]; then rm -f "$tree/$label/$device"-*.jpg; fi
    done
  fi
  cp "${new[@]}" "$tree/$label/"
  echo "commit ${SHOT_COMMIT:-?}, run https://github.com/$GITHUB_REPOSITORY/actions/runs/${GITHUB_RUN_ID:-}, $(date -u +'%Y-%m-%d %H:%M') UTC ($which screens)" \
    > "$tree/$label/info.txt"
  echo "The latest simulator pictures of each open pull request and of main, replaced by CI. How to use them: docs/SCREENSHOTS.md on main." \
    > "$tree/README.md"

  export GIT_INDEX_FILE="$tree.index"
  (cd "$tree" && git --git-dir="$repo" --work-tree=. add --all --force .)
  commit=$(git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit-tree "$(git write-tree)" -m "Simulator pictures: $label")
  unset GIT_INDEX_FILE
  # Another run may have published since: then the lease fails, and we start again from its pictures.
  if git push --quiet --force-with-lease="refs/heads/$branch:$old" origin "$commit:refs/heads/$branch"; then
    echo "${#new[@]} pictures in https://github.com/$GITHUB_REPOSITORY/tree/$branch/$label"
    exit 0
  fi
  sleep $((try * 5))
done
echo "Couldn't publish the pictures" >&2
exit 1
