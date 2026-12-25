# Release testing: what to check before a build goes to App Review

`scripts/test.sh all` covers the rules, networking and maths of every game on Linux or a Mac. It can't see the screen,
feel the controls or test the radio and SharePlay. This is the on-device half: what to play, on which phones,
over which connection, before submitting. Run all of it for the first submission; afterwards run section 1 and the
sections for the games a build touched.

The 1.0 lineup is the ten games Home shows with **Show experimental games** off: Racing, Splat Pack, Placemat
Party, Bumper Pan, Spoon Ball, Table Kickabout, Chess, Memory Match, Sketch and Who Said It?. The rest (Werewolf,
Hold'em, Crazy Eights, Cheat, Minefield, Reflex, Tic-Tac-Toe) sit in Labs, which exists only in Xcode builds
and TestFlight builds uploaded with `scripts/testflight.sh --labs`, and only need a smoke test: open, play a
round against the computer, leave.

## Phones and connections

- At least **two physical iPhones**, ideally an old small one (the smallest screen and slowest chip you support)
  and a recent one. Three phones for the games that change with 3+ players (Splat Pack, Who Said It?, Sketch).
- Everyone on the **same TestFlight build**. The lobby now names who needs to update for a game, but a submission
  run should not depend on that.
- Three ways to connect, because each one breaks different things:
  1. **Nearby** (same room, Wi-Fi on): fastest link, the baseline.
  2. **Nearby with fake lag**: turn on Show experimental games, then **Fake FaceTime lag** under it (test builds
     only: run from Xcode or upload with `--labs`). Set it on **every** phone. "Like FaceTime" adds about 150 ms
     each way with jitter and a few lost real-time updates; "Bad connection" about 375 ms and more loss. It only
     applies while Show experimental games is on. This is the quick way to feel FaceTime play
     without a call, so use it for most real-time game testing.
  3. **A real FaceTime call** (SharePlay), with the phones on **different networks**: one on Wi-Fi, one on
     cellular. Do this at least once per submission for every lineup game; fake lag only approximates it.
- Once per submission, also: an **audio-only** FaceTime call, and one phone with **Low Power Mode** on.

## 1. Every build (about 20 minutes)

- [ ] Fresh install over the previous build: profile, name and settings survive.
- [ ] First launch on a phone that never had the app: Local Network prompt appears, Home loads, nothing in Labs.
- [ ] Host and join nearby; join over FaceTime with one tap from the SharePlay prompt.
- [ ] Each lineup game: start it from the lobby, play a full round, **Play again**, then back to the lobby.
- [ ] Leave mid-game on purpose from each side (host and guest): the other phone gets a clear message, not a hang.
- [ ] Background the app on a guest for 10 seconds mid-game and come back: "Getting back to…" then back in the same match.
- [ ] Host takeover, below.
- [ ] One game against the computer in airplane mode (every lineup game has computer players except Sketch and
      Who Said It?).
- [ ] VoiceOver on Home and one lobby: every button reads a sensible label.
- [ ] Largest Dynamic Type size on Home, a lobby and one game's results: nothing clipped or overlapping.

### Host takeover (three phones: A hosts, B and C join)

The simulated phones in the tests cover the rules; only real ones show how iOS treats a sleeping radio. Do it once
nearby and once on a FaceTime call.

- [ ] A looks at another app for 5 seconds and comes back: nothing changes, A still hosts.
- [ ] Swipe KTG closed on A mid-match. B and C show "Getting back to..." with who hosts next; within about 15 seconds that
      phone says "You're hosting now", C is back in, and the match goes on from where it was, landscape games included.
- [ ] Open KTG on A within a minute and a half and tap Rejoin: A is back in the same seat, now as a guest.
- [ ] Lock A for 30 seconds mid-match instead, then unlock: A finds its seat by itself, with no second game in the Join
      list on another phone.
- [ ] Walk B (the next host) out of range for 30 seconds and back while A hosts: B ends up back in A's game.
- [ ] A taps the X mid-match and picks "Leave, B hosts": B and C go straight on. Then "End for everyone" ends it.
- [ ] Two phones only: close KTG on the host mid-match; the other phone hosts and waits, and Rejoin works.

## 2. Real-time games under lag

Play each with fake lag set to "Like FaceTime", then once on a real call. What to watch for:

- **Racing**: steering feels instant on your own kart. Bumping a rival looks solid (no driving into or through
  them before being knocked back). Items hit what they look like they hit. Rival karts move smoothly, no
  teleporting. Finish order on every phone matches.
- **Spoon Ball**: the pitch curves in, crosses the plate and goes straight into the oven mitt, with no jump or
  second curve. A hit leaves the spoon from where the ball met it, on the batter's phone and on everyone else's.
  The spoon turns as it cocks and swings and doesn't stretch out mid-swing. Swinging on time by your own screen
  connects.
- **Bumper Pan**, **Table Kickabout**, **Splat Pack**: your own piece responds at once; knocks and goals look the
  same on every phone; nothing rubber-bands after a collision.
- Then once with "Bad connection": the games stay playable and nothing desyncs or freezes, even if it feels worse.

## 3. Turn-based and call games

- **Sketch**: strokes stream live and look the same on every phone; the guess feed and "So close!" work.
- **Who Said It?**: answers stay anonymous; the reveal waits for everyone to tap Next.
- **Placemat Party**: a full board game to the end, including every minigame type that comes up; an idle player is
  auto-played.
- **Chess**, **Memory Match**: a full game each, nearby and on a call.

## 4. Mixed versions

Builds up to and including Build 8 can't play with this one at all (the message format changed underneath every
game), so for this release just check the failure is clean: with one phone on Build 8 and one on the new build,
neither crashes or hangs, and joining fails with a message rather than an endless spinner.

From the next release on, with one phone on the previous TestFlight build and one on the new one:

- [ ] Both can still meet in a lobby.
- [ ] A game whose wire format changed (its `wireVersion` went up) says who needs to update and can't be started;
      the other games start and play normally.
- [ ] Racing still shares one road (the host sends the circuit).

## 5. Before pressing Submit

- [ ] `scripts/test.sh all` passes on the commit being archived (both tiers, see TESTING.md).
- [ ] The archived build is the one tested above (same build number in TestFlight).
- [ ] The build you submit was uploaded **without** `--labs`. Install it from TestFlight first: no Show
      experimental games switch, no Labs games, no fake-lag control. (App Review gets exactly that binary.)
- [ ] Listing, screenshots, privacy policy, privacy labels, age rating and review notes: see the checklist in
      [LAUNCH_NOTES.md](LAUNCH_NOTES.md).
- [ ] Review notes say the main mode needs a FaceTime call with a second device, and that every lineup game except
      Sketch and Who Said It? can be tried alone against the computer.
- [ ] Export compliance answer decided (the app ships its own cryptography for Hold'em; see App/README.md).
