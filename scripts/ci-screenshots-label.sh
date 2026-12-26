#!/usr/bin/env bash
# The folder a run's pictures go in: pr-<number>, or main. Fails for a branch with no open pull request. CI only
# (.github/workflows/screens.yml).
set -euo pipefail
pull=${PULL:-}
if [ -z "$pull" ] && [ "$GITHUB_REF_NAME" != main ]; then
  pull=$(gh api -X GET "repos/$GITHUB_REPOSITORY/pulls" -f state=open -f head="$GITHUB_REPOSITORY_OWNER:$GITHUB_REF_NAME" \
    --jq '.[0].number // empty')
  [ -n "$pull" ] || { echo "$GITHUB_REF_NAME has no open pull request, so its pictures have nowhere to go" >&2; exit 1; }
fi
if [ -n "$pull" ]; then echo "pr-$pull"; else echo main; fi
