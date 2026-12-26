#!/usr/bin/env bash
# Runs the LocalGamesKit tests on Linux or macOS. See TESTING.md for what each tier is for.
#
#   scripts/test.sh                       the PR tier: run it before every push (a few minutes)
#   scripts/test.sh slow                  the slow tier: bot matches, learning, fuzz and soak runs, camera and
#                                         flight sweeps, and the Labs games
#   scripts/test.sh all                   everything (about 3,100 tests; over half an hour on 4 cores)
#   scripts/test.sh spoonball             Spoon Ball's quick tests and WireShapeTests, in parallel: run this while
#                                         working on Spoon Ball
#   scripts/test.sh spoonball-slow        Spoon Ball's simulations and sweeps: run once before reporting
#   scripts/test.sh --filter RacingTests  exactly what you filter, from any tier (one module, class or test); runs
#                                         one test at a time unless you add --parallel
#
# Extra arguments go to `swift test`. With a tier, `--skip` narrows it; repeated `--filter`s are OR'd, so to run part
# of a tier give the filter alone (`scripts/test.sh --filter RacingTests.RacingBotTests`).
# Set SWIFT_TEST_SCRATCH to keep the build somewhere other than .build.
#
# Prints only errors, failures and the summary lines. Exits with `swift test`'s status, so a failing test or a
# build error makes this script fail too.
set -uo pipefail
# Use the Swift already on PATH (CI's setup step puts one there); fall back to /opt/swift where it is installed.
command -v swift >/dev/null 2>&1 || export PATH=/opt/swift/usr/bin:$PATH
cd "$(dirname "$0")/../Packages/LocalGamesKit"

# Games that are only in Labs (not in the 1.0 App Store build), and the modules only they use.
labs='^(HoldEm|Cheat|CrazyEights|Werewolf|Reflex|TicTacToe|Minefield|Cards|MentalPoker)Tests\.'
# Test classes that simulate rather than check a rule: whole bot matches, learning, fuzz and soak runs, and sweeps
# over many camera or ball-flight cases. New classes named like the first group land in the slow tier on their own.
# GameCore's own bot tests stay in the PR tier: they are quick unit tests of the bot engine every game uses.
sims='^(?!GameCoreTests\.)[A-Za-z]+Tests\.[A-Za-z]*(Bot|Learning|Fuzz|Soak|Benchmark|Arena|Competitive)Tests/'
sweeps='\.(BaseballFollowCamera[A-Za-z]*|BaseballFlightBalance|BaseballFlight|BaseballFoulPop|BaseballChase|PartyBoardCameraComposition|PartyBoardIPadCamera|TrackGenerator|SteeringFeel|RaceScatter)Tests/'

tier=pr
case "${1:-}" in
  pr|slow|all|spoonball|spoonball-slow) tier=$1; shift ;;
  -*) for arg in "$@"; do
        case "$arg" in --filter|--filter=*|--skip|--skip=*) tier=custom ;; esac
      done ;;
esac

args=()
[ -n "${SWIFT_TEST_SCRATCH:-}" ] && args+=(--scratch-path "$SWIFT_TEST_SCRATCH")
case "$tier" in
  pr)   args+=(--parallel --skip "$labs" --skip "$sims" --skip "$sweeps") ;;
  slow) args+=(--parallel --filter "$labs" --filter "$sims" --filter "$sweeps") ;;
  all)  args+=(--parallel) ;;
  spoonball)      args+=(--parallel --filter '^BaseballTests\.' --filter '\.WireShapeTests/' --skip "$sims" --skip "$sweeps") ;;
  spoonball-slow) args+=(--parallel --filter "$sims" --filter "$sweeps" --skip '^(?!BaseballTests\.)') ;;
esac

echo "Running the $tier tests" >&2
# A parallel run says "[12/2687] Testing ..." for each test: the last one shows how many ran.
swift test ${args[@]+"${args[@]}"} "$@" 2>&1 | awk '
  /^\[[0-9]+\/[0-9]+\] Testing / { last = $1; next }
  /error:|failed|Executed|Test Suite .All tests/ { print; fflush() }
  END { if (last) print last " tests ran" }'
status=${PIPESTATUS[0]}
if [ "$status" -eq 0 ]; then echo "The $tier tests passed" >&2; else echo "The $tier tests failed (exit $status)" >&2; fi
exit "$status"
