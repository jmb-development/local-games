# Launch notes: getting KTG to people

Notes from a planning conversation on 2026-11-03 about where KTG stands, who it is for, how to get it onto the
App Store, and what to polish. Visual rules live in [ART_DIRECTION.md](ART_DIRECTION.md); build uploads in
[TESTFLIGHT.md](TESTFLIGHT.md).

## Why it exists

The origin story is the pitch: a dad who traveled for work, games played together over Skype, and then that went
away. KTG is that, rebuilt for FaceTime. Lead every post, listing and video with it.

## Positioning

- **Pitch:** games for two phones, whether you're across the world or in the next seat.
- **Call first.** Play over FaceTime through SharePlay is the core and carries the emotion. All games, Racing
  included, played well over a call. If they hold up on an audio-only call too, say "no video needed".
- **Offline second.** Phones in the same room connect directly: no Wi-Fi, no TV, no accounts. Planes, road trips,
  waiting rooms. This is the practical hook, not the TV-room party game (that space is crowded: Jackbox, Heads Up).
- **Free, no ads, no accounts, no video, no servers.** These are deliberate choices and a selling point. There
  are no running costs and no pressure to grow, so the app can stay small and still be fine.

## Who it is for

Not mainly friends who live near each other. The audience is people who have someone far away:

- parents who travel for work, and their kids
- military families during deployments
- co-parenting and divorced families
- grandparents with grandkids in another state
- long-distance couples
- college students and their families

The early measure of success is one family you don't know using it every week, not total downloads.

## What already exists (as of late 2026, from memory, unverified)

- **Houseparty:** video chat plus games. Huge during COVID, shut down by Epic in 2021.
- **Bunch:** party games over group video chat. Venture-backed, believed to have wound down or pivoted.
- **GamePigeon:** very popular, but turn-based games inside iMessage, not live play on a call.
- **Jackbox:** works over Zoom only by sharing the screen. Made for a TV room.
- **Caribu:** video calls where grandparents and kids read and play. Closest to the family niche. Subscription.
- **SharePlay games:** few. Most SharePlay apps are for watching, listening or whiteboards.

Takeaway: the demand is real, but the earlier attempts struggled with keeping people coming back. Being free with no
growth targets avoids the pressure that ended them. The SharePlay-native, no-account, real-games combination looks
open.

## Where to share it (low effort)

Pick three, do each once and do it well:

1. **A Reddit story post** (r/LongDistance, r/daddit, r/Parenting, r/SideProject, r/iosgaming). Story first,
   20-second clip, link. Check each sub's self-promotion rules.
2. **One short video** posted to TikTok, Reels and Shorts: a real FaceTime game with family, captioned with the
   story. Table Kickabout or Racing are the strongest visuals.
3. **The App Store featuring nomination** in App Store Connect (free). Apple likes SharePlay apps with a human story.

Optional: Show HN (the tech side, such as mental-poker Hold'em with no server, plays well there), Product Hunt,
military spouse and traveling-parent Facebook groups.

How it grows: every game needs two people, so each player who invites someone brings in a new user. Make the "get
the app so we can play" share from inside a call as easy as possible.

## App Store submission checklist

Currently TestFlight only. The developer account, bundle id and builds already exist. Still needed:

- [ ] Listing: name, subtitle, description, keywords
- [ ] Screenshots (at least one iPhone size). Lead with Table Kickabout
- [ ] Privacy policy URL (a short page is fine: no accounts, no ads, no servers)
- [ ] Privacy labels (close to "no data collected"; describe what SharePlay sends)
- [ ] Age rating questionnaire. Texas Hold'em counts as simulated gambling, so answer accurately
- [ ] Don't pick the Kids category (much stricter rules); "family" in the description is fine
- [ ] Review notes: explain that the main mode needs a FaceTime call, and that vs-computer modes can be tested alone
- [ ] Update the README game table (still lists Maze Chase)

Review risks to keep in mind:

- **Sketch and Who Said It?** share player-made drawings and text. Low risk for private play with people on your
  call. If Apple asks, add a report option; don't cut the games for this alone. (Under consideration for removal
  anyway; only cut them if they're weak games.)
- **Maze Chase** is cut from the app. Its module still exists in `Packages/LocalGamesKit` but nothing in the app
  uses it. It could be deleted outright.

## The lineup

The landmark games: Racing, Splat Pack, Placemat Party, Table Kickabout, Spoon Ball, Bumper Pan. Each is a genre
people already enjoy together, done in an original kitchen-themed way. The theme is silly in a warm way and makes
the app feel like one product. Enough to launch now.

## Visual polish: what Kickabout got right

Table Kickabout looks much better than the others. Why:

1. **A toy on a real table.** A felt tray with wooden walls on a counter, framed by jars, a rolling pin, plates and
   a bowl of lemons. It reads as a real object, so simple shapes look charming.
2. **Toy-piece players.** Peg figures like wooden board-game pieces. Nothing detailed to get wrong.
3. **Limited, consistent colors.** Mint vs. mustard on green felt and warm wood; the UI uses the same team colors.
4. **Props that are part of the joke.** Sieves for goals.
5. **A fixed, high, angled camera.** The whole field is visible like a tabletop game, with no horizon to fill.
6. **UI that matches the world.** Solid, warm, rounded score bar and buttons.

The recipe for every game: real toys on a real kitchen counter, one warm light, props framing the edges.

Small Kickabout fixes:

- [ ] Softer, round, slightly see-through player shadows (the hard black shapes look like holes in the felt)
- [ ] Larger name tags
- [ ] Fainter joystick ring, or show it only while touched (it covers the left goal area)

## Racing polish plan

The karts are good, especially the toaster kart. The gap is the world around them. In order of payoff:

1. **Put a room around the track.** A backsplash, cabinets, the bottom of the fridge, a window, and warm fog in the
   distance instead of a flat blue-gray sky and tiles running to the horizon.
2. **Warm lighting** matching Kickabout: one warm key light, clear shadows, warm materials.
3. **A toy-style track, not a highway.** Drop the asphalt and white lane dashes. Use snap-together plastic track,
   a placemat ribbon, a cutting-board straight or a dish-towel section with soft walls.
4. **Big props close to the track** (a cereal box, a kettle, stacked mugs, a fork to drive under) for scale and a
   sense of speed.
5. **HUD contrast.** See-through glass over a light scene washes out ("No item" and Brake are barely readable).
   Use Kickabout's solid warm buttons. Move the hint bubble off the kart. Keep the minimap off the scene.
6. **Check the black pill on the left edge.** If it isn't the Dynamic Island showing in a screen recording, it's a
   rendering bug.

Splat Pack and Bumper Pan already suit the tabletop recipe and would benefit next, then Spoon Ball.

## Later: the kitchen RPG

A mostly-offline, kitchen-themed action RPG. Each world is generated from the player's profile ID, progress is
saved on their phone, and friends can join your world to fight bosses built for more than one player.

- It's the one idea that solves the "reason to come back" problem: a shared world you return to with family.
- **Don't hold the launch for it.** Ship the current lineup. If the RPG happens, release it as a big update, which
  also gives a second moment to post about the app.
- **Smaller scope than an open world:** a home kitchen hub, generated areas branching off it, a boss at the end of
  each.
- Big, readable boss wind-ups (the hard-fantasy style) make 50-150 ms of SharePlay lag feel fair. The networking
  is not the hard part; hand-tuning each boss is.

## Suggested order

1. App Store submission (the checklist above).
2. The story post plus one Kickabout or Racing clip; the featuring nomination.
3. Racing visual pass, then the other real-time games.
4. See who sticks around before deciding on the RPG.
