#!/usr/bin/env bash
# Regenerates App/LocalGames.xcodeproj from App/project.yml with XcodeGen (macOS).
#
# Use this only if the hand-written project ever drifts or gets damaged. It overwrites
# App/LocalGames.xcodeproj (your Signing team choice lives in it, so set the team again afterwards).
#
#   brew install xcodegen      # once
#   scripts/regen-xcodeproj.sh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$repo_root/App"

if ! command -v xcodegen >/dev/null 2>&1; then
    echo "error: xcodegen is not installed. Install it with 'brew install xcodegen' (or 'mint install yonaskolb/XcodeGen')." >&2
    exit 1
fi

cd "$app_dir"
xcodegen generate --spec project.yml --project .
echo "Regenerated $app_dir/LocalGames.xcodeproj"

# Sanity-check the result with the same checker that validates the hand-written project. XcodeGen may lay the
# file out slightly differently (object IDs, group order), so a failure here is a prompt to look, not a blocker.
if command -v python3 >/dev/null 2>&1; then
    if ! python3 -I "$repo_root/scripts/check_pbxproj.py" "$app_dir/LocalGames.xcodeproj"; then
        echo "warning: check_pbxproj.py reported differences in the regenerated project (see above)." >&2
    fi
fi
