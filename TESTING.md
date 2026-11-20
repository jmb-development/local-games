# Testing

This is an early-stage app with one person's self-hosted runner, so CI is kept small on purpose. The point of CI
is to confirm a pull request, not to find out whether it works. You find that out on your own machine first.

## The two tiers

**PR tier** (`scripts/test.sh`, runs in CI on every pull request that touches `Packages/`):

- the rules, scoring and turn flow of the ten 1.0 games: Racing, Table Kickabout (`Football`), Placemat Party
  (`PartyBoard`), Splat Pack (`PerkDuel`), Bumper Pan (`Bumper`), Spoon Ball (`Baseball`), Who Said It?, Sketch,
  Chess and Memory Match;
- the shared code every game stands on: `GameCore` (bot engine included), `Networking` (lobby, wire messages,
  reconnect and rejoin), `AppUI` logic, `GameCatalog` (with a dropped-phone check in every 1.0 game) and
  `RealtimeKit`.

These tests are deterministic and quick. Together they should finish in a few minutes on the runner.

**Slow tier** (`scripts/test.sh slow`, never automatic):

- simulations rather than rule checks: classes named `…BotTests`, `…LearningTests`, `…FuzzTests`, `…SoakTests`,
  `…BenchmarkTests`, `…ArenaTests` and `…CompetitiveTests` (whole bot matches, learning runs, random games);
- sweeps over many camera or ball-flight cases (Spoon Ball's follow-camera and flight sweeps, Placemat Party's
  camera composition, Racing's track generator, steering feel and scatter);
- the Labs games (Hold'em, Cheat, Crazy Eights, Werewolf, Reflex, Tic-Tac-Toe, Minefield) and the modules only
  they use (`Cards`, `MentalPoker`).

Run it by hand when you change a bot, a game's balance or a Labs game, and before a release
(`scripts/test.sh all` runs both tiers). In CI it runs only when started by hand: Actions, Tests, Run workflow,
tier `slow` or `all`.

The tiers are set in `scripts/test.sh`. A new test class is in the PR tier unless its name or module puts it in
the slow tier, so name a simulation class `…BotTests`, `…FuzzTests` or `…SoakTests`, and keep anything in the PR
tier under a second or so. `GameCore`'s own bot tests are the exception: they are quick unit tests of the bot engine
and stay in the PR tier whatever they are called.

## How agents work with CI

1. **Test locally before you push.** Run the tests for what you changed (`scripts/test.sh --filter RacingTests`,
   or one class or test), and `scripts/test.sh` if you touched shared code.
2. **Don't wait on CI.** After you push, move on. Check the result later, or when you're woken about it.
3. **When CI fails, reproduce it locally** with just the failing test
   (`scripts/test.sh --filter 'RacingTests.KartTests/testBoost'`), fix it, and push once. Never re-run the
   whole suite in CI to check one test.
4. **Never add macOS jobs, Xcode builds or archives to CI.** John builds and archives the app in Xcode himself.
