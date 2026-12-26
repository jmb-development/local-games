# Looking at the app without a Mac

CI opens the app on an iPhone and an iPad simulator on every pull request and on main, and takes a picture of the main
screens and of each 1.0 game: starting or being played, and its results. The latest pictures are on the
[`ui-screenshots`](https://github.com/jmb-development/local-games/tree/ui-screenshots) branch, in a folder for `main`
and one for each open pull request from this repository (`pr-82`), unless it only changes docs. Nobody has to work on a
screen blind: look before and after.

## Before and after

1. **Before you change a screen**, get main's pictures and open the ones of the screen you are changing:

   ```
   scripts/get-screenshots.sh main        # into a new folder in screenshots/ (not committed)
   ```

   They are plain JPEGs named `<device>-<screen>.jpg`, like `iphone-racing-race.jpg`. An agent opens one with its file
   reading tool.
2. **Change it, test it, and open a pull request.** The **Screens** run takes about an hour once GitHub has a Mac
   free. Don't sit and wait for it.
3. **Get the pull request's pictures** and compare the same file names, on the iPhone and the iPad:

   ```
   scripts/get-screenshots.sh pr-82
   ```

   `iphone-info.txt` and `ipad-info.txt` say which commit each device's pictures show (your commit merged with main).
   Check that it is yours: a device GitHub had no Mac for keeps its older pictures. A `PROBLEM` line is a screen that
   crashed, didn't open or got no picture, and fails the run. A `NOTE` doesn't.
4. **Say in the pull request what you looked at** and what still looks wrong.

To take only a few screens again, start the workflow by hand on your branch with a pattern. The rest of the folder's
pictures stay as they were:

```
gh api -X POST repos/jmb-development/local-games/actions/workflows/screens.yml/dispatches \
  -f ref=<your branch> -f 'inputs[screens]=racing|home'
```

## When the simulator stops the app

CI's simulators now and then stop an app that draws 3D: the simulator's graphics driver (`MTLSimDriver`, "ended by
METAL") loses the process it draws in, because the Mac's graphics stop taking its work. None of that is on a phone. The
run restarts the simulator, takes that screen again, up to twice, and leaves a `NOTE`. Any other crash is a `PROBLEM`,
and so is a third stop in a row. The run's log has every crash report in short, and how much memory the app used for
each picture.

It happens just as a 3D scene opens, and what the scene is made of decides how often. Lap Dash, opened over and over on
the iPad (Dec 26), stopped 6 times in 10 as it is, 1 in 10 without cast shadows and never in 9 with plain surfaces
(`KitchenMaterial` at `simple`). So the last try is at the low graphics level, which has plain surfaces, no shadows and
fewer props, and its `NOTE` says so: use that picture for where things sit, not for the look. A scene that needs that
try often asks a lot of the graphics as it opens, so look there first if it stutters on a phone.

To see how much memory whole matches use, run it with the pattern `measure` (or `measure-racing`). It takes no pictures. A
simulator draws in a process beside the app, so an app's memory on a phone is about the app's plus what the graphics grew
by. Xcode's memory gauge with the app on a phone is the real number.

## On a Mac

Build the app for the simulator in Debug, then
`scripts/ci-screenshots.sh <path to LocalGames.app> <folder> iphone 'racing|home'`.

## What a picture can't tell you

A picture shows that a screen opens, and how it looks at one moment. It doesn't show motion, timing, touch or sound, or
whether a game plays well: that takes a phone. The simulator also draws 3D without a phone's graphics chip, so judge
layout, size, color and readability here, not smoothness.

Matches start the same way every time (same player, track, cards and words), but the computer players' names and faces
vary, and real-time games don't play out to the frame. So two pictures of one screen are alike, not identical, and one
can land on a countdown or a pause. That is not a bug.

## Adding a screen

The list is in `scripts/ci-screenshots.sh`: a name, what to open, and when to take each picture. That is seconds after
the screen has opened (in the middle of a Placemat match, after its 3D scene is there) or, for `watch:`, seconds of the
match played: the match stops there until its picture is taken.
What it opens is the app's debug launch argument, which works in Xcode's scheme arguments too (test builds only, never
the App Store build):

| `-LGDebugScreen` | Opens |
| --- | --- |
| `home`, `intro`, `welcome`, `profile`, `host`, `join`, `lineup` | that screen |
| `tiny-people`, `tiny-hair`, `tiny-poses`, `tiny-tones` | the characters by themselves: up close, every haircut, bent into poses, and every tone of skin beside its swatch |
| `detail:<game>`, `computer:<game>` | the game's page, or its computer players sheet |
| `lobby:<game>`, `friends:<game>` | the lobby, alone or with three made-up friends in it |
| `play:<game>` | a match against the computer, waiting for you to play |
| `play:party-board:<moment>` | Placemat Party in the middle of something: `turn`, `fork`, `shop`, `mouse`, `spoon`, `flood`, `duel`, `rush`, `cookout`, `grill`, `raccoon`, `lid`, `flare`, `garden`, `pot`, `magpie`, `hose`, `crumbs`, `pan`, `peas`, `tug`, `laps`, `icing`, `kickoff`, `pin`, `cake`, `results`, `bonus`, `finale` (`PartyBoard.Staging`) |
| `watch:<game>` | a match that plays itself, your seat too |
| `over:<game>` | the results of a finished match |

Something it can't open is a crash, so the run fails rather than showing Home. The code is `DebugScreens` and `HomeView`
(AppUI) and `DebugPilot` (GameCore). Sketch and Who Said It? have no computer players, so each has a small scripted one
for this (`makeDebugPlayer`).

## How the pictures get there

`.github/workflows/screens.yml` takes them. One small job of it, which runs none of the app, can write to the repository.
It only runs for this repository's own branches, never a fork's, and only writes `ui-screenshots`: a branch of one
commit, replaced each time, so the pictures never add to the history. Never merge that branch or put anything else on
it. A closed pull request's folder goes the next time pictures are published.
