#!/usr/bin/env bash
# CI's test runner (Linux). Runs a tier from TESTING.md one test class per process, a few at a time, each under a
# time limit, so one stuck test can't hold the runner for hours: a class that runs out of time is run once more,
# and fails the job only if it runs out again (or fails outright).
#
#   scripts/ci-test.sh [pr|slow|all]      default pr; build first (`swift build --build-tests`)
#
# Why: Swift's Linux XCTest runs every test as a main-actor job and now and then loses that job, so the process
# waits forever (seen on Swift 6.0 and 6.2, even for a class that takes milliseconds; with lldb: the main thread
# idles in the run loop, nothing is queued). It's in the toolchain, not this code.
# On a Mac use scripts/test.sh, which runs the same tiers through `swift test`.
#
# Build optimized, as CI does: Spoon Ball's figure posing is many times slower in a debug build. DEBUG keeps the parts
# only test builds have (Labs, Spoon Ball's practice and recorder) in, which some tests need:
#   swift build --build-tests -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG
# Set SWIFT_TEST_SCRATCH to the build's scratch path, CI_CONFIG to the configuration built (release or debug, default
# release). CI_CLASS_TIMEOUT sets the time limit per class in seconds (default 480: the longest, Spoon Ball's stealing
# games, takes about four and a half minutes); CI_JOBS how many classes run at once (default: the number of cores).
set -uo pipefail
scripts=$(cd "$(dirname "$0")" && pwd)
cd "$scripts/../Packages/LocalGamesKit"

tier=${1:-pr}
scratch=${SWIFT_TEST_SCRATCH:-.build}
config=${CI_CONFIG:-release}
limit=${CI_CLASS_TIMEOUT:-480}
jobs=${CI_JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu)}

# Keep these in step with scripts/test.sh.
labs='^(HoldEm|Cheat|CrazyEights|Werewolf|Reflex|TicTacToe|Minefield|Cards|MentalPoker)Tests\.'
sims='^(?!GameCoreTests\.)[A-Za-z]+Tests\.[A-Za-z]*(Bot|Learning|Fuzz|Soak|Benchmark|Arena|Competitive)Tests/'
sweeps='\.(BaseballFollowCamera[A-Za-z]*|BaseballFlightBalance|BaseballFlight|BaseballFoulPop|BaseballChase|PartyBoardCameraComposition|PartyBoardIPadCamera|TrackGenerator|SteeringFeel|RaceScatter)Tests/'

list=$(swift test list --skip-build -c "$config" --scratch-path "$scratch" 2>/dev/null) || {
    echo "Couldn't list the tests: build them first (see the top of this script)" >&2
    exit 1
}
case "$tier" in
  pr)   tests=$(grep -Pv "$labs|$sims|$sweeps" <<<"$list") ;;
  slow) tests=$(grep -P "$labs|$sims|$sweeps" <<<"$list") ;;
  all)  tests=$list ;;
  *)    echo "Unknown tier '$tier' (pr, slow or all)" >&2; exit 2 ;;
esac
# Whole classes (Module.Class), each run as one process.
classes=$(cut -d/ -f1 <<<"$tests" | sort -u)
count=$(grep -c . <<<"$classes")
binary="$scratch/$config/LocalGamesKitPackageTests.xctest"
[ -x "$binary" ] || { echo "No test binary at $binary" >&2; exit 1; }

logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT

run_class() {
    local class=$1 log="$logs/$1.log" rc
    for try in 1 2; do
        timeout --kill-after=5 "$limit" "$binary" "$class" >"$log" 2>&1
        rc=$?
        [ "$rc" -ne 124 ] && [ "$rc" -ne 137 ] && break
        echo "$class: ran out of time (try $try)" >&2
    done
    if [ "$rc" -ne 0 ]; then
        echo "FAILED $class (exit $rc)"
        grep -E "error:|failed|started at" "$log" | grep -v "Test Suite" | tail -20
        touch "$logs/$class.failed"
    fi
    grep -E "^\s+Executed [0-9]+ tests?" "$log" | tail -1 >"$logs/$class.count"
    return 0
}
export -f run_class
export binary limit logs

start=$(date +%s)
[ "$count" -gt 0 ] || { echo "No tests in the '$tier' tier" >&2; exit 1; }
xargs -P "$jobs" -I{} bash -c 'run_class "$@"' _ {} <<<"$classes"
# Every class must have finished with a result: a worker that was killed leaves none.
for class in $classes; do
    [ -s "$logs/$class.count" ] || [ -e "$logs/$class.failed" ] || {
        echo "FAILED $class (no result)"
        touch "$logs/$class.failed"
    }
done
failed=$(find "$logs" -name '*.failed' | wc -l | tr -d ' ')
ran=$(cat "$logs"/*.count 2>/dev/null | awk '{n += $2} END {print n + 0}')
echo "$ran tests in $count classes, $((($(date +%s) - start)))s" >&2
if [ "$failed" -eq 0 ]; then echo "The $tier tests passed" >&2; exit 0; fi
echo "The $tier tests failed: $failed class(es)" >&2
exit 1
