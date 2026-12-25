# Testing

CI runs everything on every pull request: all the tests on Linux and on a Mac, and the iOS app build, on GitHub's
standard runners, which are free for this public repository. The point of CI is still to confirm a pull request, not
to find out whether it works. You find that out on your own machine first.

## The two tiers

**PR tier** (`scripts/test.sh`, run on your own machine before every push):

- the rules, scoring and turn flow of the ten 1.0 games: Racing, Table Kickabout (`Football`), Placemat Party
  (`PartyBoard`), Splat Pack (`PerkDuel`), Bumper Pan (`Bumper`), Spoon Ball (`Baseball`), Who Said It?, Sketch,
  Chess and Memory Match;
- the shared code every game stands on: `GameCore` (bot engine included), `Networking` (lobby, wire messages,
  reconnect and rejoin), `AppUI` logic, `GameCatalog` (with a dropped-phone check in every 1.0 game) and
  `RealtimeKit`.

These tests are deterministic and quick. Together they should finish in a few minutes on the runner.

**Slow tier** (`scripts/test.sh slow`):

- simulations rather than rule checks: classes named `…BotTests`, `…LearningTests`, `…FuzzTests`, `…SoakTests`,
  `…BenchmarkTests`, `…ArenaTests` and `…CompetitiveTests` (whole bot matches, learning runs, random games);
- sweeps over many camera or ball-flight cases (Spoon Ball's follow-camera and flight sweeps, Placemat Party's
  camera composition, Racing's track generator, steering feel and scatter);
- the Labs games (Hold'em, Cheat, Crazy Eights, Werewolf, Reflex, Tic-Tac-Toe, Minefield) and the modules only
  they use (`Cards`, `MentalPoker`).

Run it yourself when you change a bot, a game's balance or a Labs game, and before a release
(`scripts/test.sh all` runs both tiers). CI runs both tiers on every pull request.

The tiers are set in `scripts/test.sh`. A new test class is in the PR tier unless its name or module puts it in
the slow tier, so name a simulation class `…BotTests`, `…FuzzTests` or `…SoakTests`, and keep anything in the PR
tier under a second or so. `GameCore`'s own bot tests are the exception: they are quick unit tests of the bot engine
and stay in the PR tier whatever they are called.

## Working on one game

`--filter` runs exactly what you name, from both tiers, one test at a time, so filtering a whole game module pulls in
its simulations too (Spoon Ball's flight-balance and follow-camera sweeps take minutes each). For Spoon Ball use the
focused modes instead; both run in parallel:

- `scripts/test.sh spoonball`: Spoon Ball's quick tier plus `WireShapeTests`, about two minutes on a MacBook Air
  (debug builds pose the figures slowly, so keep its sweeps small). Run this while you work.
- `scripts/test.sh spoonball-slow`: Spoon Ball's simulations and sweeps (`…BotTests`, `…SoakTests`,
  `…CompetitiveTests`, the flight, flight-balance, follow-camera, foul-pop and chase sweeps), about nine minutes, most of it the
  follow-camera sweep.
  Run it once before you report, not on every change.

For one class or test, `--filter` is still right (`scripts/test.sh --filter BaseballTests.BaseballThrowTests`); add
`--parallel` when the filter covers more than a few classes.

## What a good Spoon Ball test checks

Spoon Ball changes every day: tuning, poses, the camera, the computers. A test should fail only when something a
player or the rules would notice is broken, not when a number was deliberately changed. Before you add or fix a
test, ask "what would a player, or the other phone, see go wrong if this failed?" If the answer is "nothing, a
constant moved", it is the wrong test.

Check:

- **The rules.** Counts, outs, force and tag plays, runs, innings, who bats and who fields.
- **Sync and the wire.** The host and every phone agree; an old view still decodes; nothing new is sent while a
  feature's gate is off.
- **Determinism.** The same seed and inputs give the same game.
- **What the player must see.** The ball, the fielder going for it, the bases at a throw: on screen and clear of
  the thumbs and the HUD.
- **No clipping and no jumps.** Nothing goes into the table or the wall, arms stay out of the body, the ball is
  in the glove at a catch, and nothing moves further in a frame than it can.
- **Balance as a band.** A foul rate between a quarter and a third, drops by level, steals by skill: a range the
  design wants, over enough games or seeds that one change of luck can't flip it.
- **Relations, not values.** "Pro's window is tighter than Easy's", "the pad's guard is shorter than the gap
  between taps", "the far ball is boosted, up to a cap", rather than the numbers themselves.

Don't:

- **Pin a tuning constant** (`XCTAssertEqual(B.diveWindow, 0.26)`), a pixel rectangle, a camera position, or a
  formula copied out of the code. If a constant matters, assert what it is for.
- **Pin what one seed does.** Search seeds for the situation you need ("the first grounder with a runner on
  first"), or assert a rate over many seeds. Never keep a hand-made list of seeds that happen to work, and never a
  recorded golden file of per-seed outcomes.
- **Test a look or setting that doesn't ship.** Test the sizes and builds players get (`SpoonBallProportions` as
  it stands, flight on and off while that gate exists), not the knobs' other positions.
- **Copy another test's check** at another scale or through another helper. One strict check beats two.
- **Sweep more than needed in the quick tier.** Poses are smooth: a 5 by 5 grid of aims and a dozen moments of a
  swing find what 121 aims and 29 moments do. A sweep over hundreds of plays or whole bot games belongs in a
  class the slow tier picks up (`…SoakTests`, `…BotTests` or a listed sweep).
- **Spam failures.** A sweep should stop after a few failing cases and say which invariant broke, with the seeds
  (`BaseballFollowCameraTests.everyWatch` does this).

When a deliberate change breaks a test, look at what the test protects. If the invariant still holds and only the
number moved, rewrite the test to check the invariant. Don't re-record the number.

## How agents work with CI

1. **Test locally before you push.** Run the tests for what you changed (`scripts/test.sh --filter RacingTests`,
   or one class or test), and `scripts/test.sh` if you touched shared code.
2. **Don't wait on CI.** After you push, move on. Check the result later, or when you're woken about it.
3. **When CI fails, reproduce it locally** with just the failing test
   (`scripts/test.sh --filter 'RacingTests.KartTests/testBoost'`), fix it, and push once. Never re-run the
   whole suite in CI to check one test.
4. **Standard runners only, no secrets.** The repository is public, so anyone's pull request runs these jobs. Never
   use a self-hosted runner, `pull_request_target`, a write token or a secret, and no `-large` or `-xlarge` runner
   (those are billed). John archives and uploads the app in Xcode himself, so CI never signs or archives it.

**What CI does** (`.github/workflows/tests.yml`), on every pull request and on main. Changes to docs only are
skipped, and a new push stops the run it replaces.

| Job | What it runs |
| --- | --- |
| All tests (Linux) | Both tiers from an optimized build, one test class per process (`scripts/ci-test.sh`) |
| All tests (Mac) | The same tests on macOS (`scripts/test.sh all`), also from an optimized build |
| iOS app (Debug), iOS app (Release) | The app compiled in Xcode 27, for the simulator and for devices, unsigned |
| in iOS app (Debug) | The app opened on an iPhone and an iPad simulator (`scripts/ci-screenshots.sh`): the main screens, a match against the computer in eight of the 1.0 games, and the lobby for Sketch and Who Said It?, which have no computer players. A crash fails the job |

The simulator pictures are kept with the run for three days: open the run on GitHub and download **screenshots** under
Artifacts. Look at them when a change touches something a player sees. A picture shows that a screen opens and how it
looks, not that the game plays well: that still takes a phone.

The optimized builds are made with `DEBUG` set, so the parts only test builds have (Labs, Spoon Ball's practice and
recorder) are tested too. To run them the same way:
`scripts/test.sh slow -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG`.

Swift's Linux XCTest now and then loses a test's main-actor job, and the process then waits forever (a toolchain bug,
checked with lldb on Swift 6.0 and 6.2). So `scripts/ci-test.sh` gives each class a time limit and one retry. A class
that runs out of time twice on Linux and passes on the Mac is that bug, or a class that has grown too slow. Two
Linux-only rules for tests, which the build checks: a synchronous test on a `@MainActor` class doesn't compile into
Linux's test list, so make main-actor tests `async`; and guard `import simd` with `#if canImport(simd)`.

## Playtesting Spoon Ball on a phone

Test builds (Xcode and Labs/TestFlight builds, never the App Store build) record every Spoon Ball match on the phone,
so a play that felt wrong can be read back exactly. Nothing is sent to the other phones.

**Recording.** Each match is one file, `Documents/Playtests/spoonball-<date>_<time>.jsonl` in the app's container
(JSON Lines; the newest 60 are kept, each stops at 6 MB). The host phone writes the whole match: every input from
every player and computer, the pitch and its grade, the swing and its contact, the ball off the spoon (where it
lands, bounces, hits the wall), every fielding chance and how it ended, throw picks and throws, the covers on the
bags, every runner's legs, every Out and Safe with the timing behind it, the board, how long each play took, and
five snapshots a second of the ball, the runners and the fielders in the play. Every phone also writes the views as
they arrive, the actions it sends and its own marks. Code: `Sources/Baseball/BaseballRecorder.swift` (the hook is
`Baseball.reduce`, around the game's `reduceGame`).

**Marking a moment.** When something feels weird, mark it right then: tap twice with two fingers anywhere on the
screen (the top half is best: a finger on the bottom half also swings or catches), or open the "..." menu and pick
**Felt weird** (the first item). The phone taps and says "Marked". Swing timings in a recording include the batter's
lead (`Baseball.swingLead`, 0 since 3c74557; it was 40 ms for one build, when a swing logged at -25 ms was tapped
65 ms before the ball crossed). The summary shows what happened in the 5 seconds either side.

**Practice.** In a match against the computer, open "..." and pick **Practice**: choose what you play (Bat and run,
or Field), the ball (a live pitch, or a scripted ball: grounders to each infielder, a comebacker, liners to each
outfielder, the gaps, a deep fly, a pop-up, a bunt, a home run, or any of them), the outs, the runners and the
count, then Start. **Again** (top of the screen) sets the same situation up again; the x stops. With a scripted ball
the ball is hit for you, so let the pitch go (or swing at anything) and run; fielding, the pitch is thrown for you.
It all runs on the normal host. The test-only hook is `State.practiceBall` (`Sources/Baseball/BaseballPractice.swift`).

**Pulling the files.** Plug the phone in (or have it on the same Wi-Fi), unlock it, then:

```
scripts/pull-playtests.sh                 # the first paired iPhone; or pass a UDID or name
python3 scripts/summarize-playtest.py playtests/spoonball-<date>_<time>.jsonl
```

`playtests/` is git-ignored. The summary lists the flags first, each with its context, then every pitch: one line
for a ball, strike or foul, and for a ball in play its timeline (seconds from contact) and numbers: contact to first
touch, glove to release, throw flight, how long the ball was held, and the play's length. `--snaps` adds every
snapshot; `--context 8` widens the window around flags. When John says a play felt weird, pull, summarize and read
the flagged play before changing anything.
