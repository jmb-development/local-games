#!/usr/bin/env bash
# Runs the whole LocalGamesKit test suite on Linux or macOS.
set -euo pipefail
export PATH=/opt/swift/usr/bin:$PATH
cd "$(dirname "$0")/../Packages/LocalGamesKit"
swift test "$@" 2>&1 | grep -E "error:|failed|Executed|Test Suite 'All tests'" || true
