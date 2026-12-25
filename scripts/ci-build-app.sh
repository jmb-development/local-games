#!/usr/bin/env bash
# Compiles the iOS app, unsigned: Debug for the simulator, Release for devices. CI only; the log goes to a file, and on
# failure only the compile errors are shown.
#
#   scripts/ci-build-app.sh <Debug|Release> <derived data folder>
set -uo pipefail
configuration=$1 derived=$2
case "$configuration" in
  Debug) destination='generic/platform=iOS Simulator' ;;
  Release) destination='generic/platform=iOS' ;;
  *) echo "Debug or Release, not '$configuration'" >&2; exit 2 ;;
esac
cd "$(dirname "$0")/.."
xcodebuild -version
log=$(mktemp)
if ! xcodebuild build -project App/LocalGames.xcodeproj -scheme LocalGames -configuration "$configuration" \
    -destination "$destination" -derivedDataPath "$derived" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO > "$log" 2>&1; then
  grep -E "error:" -A3 "$log" | head -150
  tail -20 "$log"
  exit 1
fi
tail -3 "$log"
