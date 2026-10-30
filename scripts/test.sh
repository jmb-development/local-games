#!/usr/bin/env bash
# Runs the whole LocalGamesKit test suite on Linux or macOS. Extra arguments go to `swift test`
# (for example: scripts/test.sh --filter TicTacToeTests).
#
# Prints only errors, failures and the summary lines. Exits with `swift test`'s status, so a failing test or a
# build error makes this script fail too.
set -uo pipefail
export PATH=/opt/swift/usr/bin:$PATH
cd "$(dirname "$0")/../Packages/LocalGamesKit"
swift test "$@" 2>&1 | grep -E "error:|failed|Executed|Test Suite 'All tests'"
status=${PIPESTATUS[0]}
exit "$status"
