import Foundation
import RealtimeKit

// Every number that shapes how Splat Pack plays, in one file. Lengths are world units ("u"), times are seconds,
// speeds are u/s. x grows right and y grows DOWN, so "up" is negative y and gravity is positive.
//
// This is the file to edit when tuning by playing. Nothing here is read by the wire format.

extension PerkDuel {
    public enum Tuning {
        // MARK: Clock

        public static let stepRate: Double = 30
        public static let dt: Double = 1 / stepRate

        // MARK: Body (spec 2.1)

        /// Half-size of a fighter's collision box. `Body.pos` is its centre; feet are at `pos.y + bodyHalf.y`.
        public static let bodyHalf = Vec2(10, 14)
        /// Peas test against a circle of this radius at `pos` (smaller than the figure, so grazes miss).
        public static let hurtRadius: Double = 11
        /// 165 since the 1.0 playtest ("hard to move around the map smoothly"; it was 150), with the accelerations
        /// raised to match, so full speed still comes in four steps.
        public static let runSpeed: Double = 165
        public static let groundAccel: Double = 1600
        public static let groundFriction: Double = 1800
        public static let airAccel: Double = 1100
        public static let gravity: Double = 1500
        public static let jumpSpeed: Double = 465
        /// Letting go of jump while rising faster than this clamps the rise to it.
        public static let jumpCutSpeed: Double = 190
        public static let airJumps = 1
        public static let airJumpSpeed: Double = 400
        public static let coyoteTime: Double = 0.13
        public static let jumpBuffer: Double = 0.15
        public static let maxFall: Double = 640
        /// Gravity multiplier while the stick is held down in the air.
        public static let fastFallMul: Double = 1.5
        public static let dropThroughTime: Double = 0.20
        /// Air-aim hover: while airborne, falling and the aim thumb is down (`DuelInput.fire`), gravity is multiplied
        /// by `airAimHoverGravity`, for at most `airAimHoverTime` seconds per time in the air (back on landing). It
        /// gives a kid time to line up a flick at the top of a jump. Not while holding the stick down (fast fall) or
        /// gliding (Napkin Glide is stronger and has no limit). Runs inside `Movement.step`, so the host and the
        /// phone's prediction agree.
        public static let airAimHoverGravity: Double = 0.5
        public static let airAimHoverTime: Double = 0.45
        /// Ledge assist: a body in the air moving into the side of a Box whose top is at most this far above its
        /// feet, or arriving over the end of a plank whose line is at most this far above its feet, is popped up
        /// onto it (kids constantly fall just short). Only while rising or falling slower than `ledgeAssistFall`;
        /// never while dropping through a plank or holding the stick down.
        public static let ledgeAssist: Double = 11
        public static let ledgeAssistFall: Double = 300
        /// The roll (the dash): 104 u in 0.2 s, then it carries. Punchier since the playtest (it was 430 for 0.18 s,
        /// 0.45 kept, 1.8 s to recharge).
        public static let rollSpeed: Double = 520
        public static let rollTime: Double = 0.2
        public static let rollCooldown: Double = 1.3
        /// Share of the roll's velocity kept when it ends on the ground (friction and the stick then take it back to a
        /// run within about 0.1 s).
        public static let rollExitFactor: Double = 0.65
        /// Share kept when it ends in the air, where nothing slows it: lower, so an air dash does not fling a
        /// figure off the map (208 u/s, a little over a run).
        public static let airRollExitFactor: Double = 0.4
        /// Steps after a roll during which peas still pass through.
        public static let rollGraceSteps = 2
        public static let hitstun: Double = 0.20
        /// Control left while stunned (ground friction is off altogether).
        public static let stunAccelFactor: Double = 0.25
        public static let maxBodySpeed: Double = 900

        /// Stick reading below which the stick counts as centred for running.
        public static let stickDeadZone: Double = 0.05
        /// Stick-down reading that means "down" (drop through, fast fall, absorb a springy landing).
        public static let stickDown: Double = 0.6
        /// Stick reading that picks a roll direction or presses into a wall.
        public static let stickDirection: Double = 0.3

        /// For ball contact a fighter is a circle of this radius at `pos + ballContactOffset`.
        public static let ballContactRadius: Double = 12
        public static let ballContactOffset = Vec2(0, 2)
        /// A ball contact whose normal points up more than this counts as standing on the ball.
        public static let ballStandNormal: Double = -0.5

        /// A walking fighter steps up onto a Box top at most this far above its feet (the jar beside the cracker).
        public static let stepHeight: Double = 9
        /// A grounded fighter follows a surface that is at most this far below its feet (slopes, small steps).
        public static let groundSnapDown: Double = 8
        /// A grounded fighter follows its own moving support up by at most this much in one step.
        public static let groundSnapUp: Double = 16
        /// Bodies slide on planks tilted more than this (radians).
        public static let slideAngle: Double = 10 * .pi / 180
        /// Share of gravity along the slope that becomes the slide.
        public static let slideFactor: Double = 0.6
        /// Longest single move before collision is tested again (keeps fast bodies out of thin walls).
        public static let bodySubStep: Double = 6

        // Suction Cups, Napkin Glide, Sponge Soles, Pop-Up Toaster (the perk packages switch these on).
        public static let wallSlideSpeed: Double = 50
        public static let wallJumpAway: Double = 240
        public static let wallJumpUp: Double = 430
        /// Shortest Box side a fighter can cling to.
        public static let gripMinHeight: Double = 28
        public static let hangSpeedFactor: Double = 0.6
        public static let hangMaxTime: Double = 3
        public static let hangRestTime: Double = 1
        public static let glideFallSpeed: Double = 90
        public static let glideAirAccelMul: Double = 1.3
        public static let pogoMinSpeed: Double = 200
        public static let pogoFactor: Double = 0.85
        public static let popUpSpeed: Double = 640

        // MARK: Rounds (spec 2.5)

        public static let baseHP: Double = 100
        public static let fallDamage: Double = 40
        /// The kill line is this far below the bottom of the map.
        public static let killMargin: Double = 70
        /// A body this far past either side of the map has fallen.
        public static let sideMargin: Double = 60
        public static let setBackHeight: Double = 40
        public static let setBackUntouchable: Double = 1.2
        /// A fall within this many steps of being hit is credited to the hitter (3 s).
        public static let fallCreditSteps = 90
        public static let kettleStart: Double = 25
        /// Knockback grows by this share per second after the kettle boils (0.04: half again by the round cap).
        public static let kettleRamp: Double = 0.04
        public static let roundCap: Double = 45

        public static let countdownSteps = 60
        public static let roundOverSteps = 60
        public static let pickSteps = 360
        public static let matchOverSteps = 105

        /// Round wins needed to take the match.
        public static func winsToTake(players: Int) -> Int { players <= 2 ? 5 : 4 }

        /// A round that starts with at least `widerMapsFrom` players in it is played on the map's wider cut
        /// (`DuelMaps.widenings`: 120 to 220 u wider, same heights, spawns spread out), so four players have room
        /// to spread out. The host decides per round and sends it (`PublicView.wide`); phones build the same map.
        /// Off: every round is on the two-player maps.
        public static let widerMapsForMore = true
        public static let widerMapsFrom = 3

        // MARK: Peas (spec 4.1, 4.2)

        /// Launch speed at power 1.
        public static let shotSpeed: Double = 520
        /// The weakest flick (aim power floor).
        public static let minPower: Double = 0.55
        public static let shotGravity: Double = 700
        public static let shotRadius: Double = 5
        public static let damage: Double = 18
        /// Seconds between peas: 0.65 is about one and a half a second.
        public static let fireInterval: Double = 0.65
        /// Releases that can wait out the fire interval; more than this and the oldest are dropped.
        public static let maxQueuedReleases = 2
        public static let magazine = 5
        public static let reloadTime: Double = 1.3
        /// Not firing for this long with a part-full bowl starts a reload by itself.
        public static let idleReloadDelay: Double = 0.7
        public static let shotLife: Double = 2.4
        public static let baseBounces = 1
        /// Speed kept along the normal on a bounce that spends one.
        public static let restitution: Double = 0.60
        /// Speed kept along the surface on a bounce that spends one.
        public static let bounceTangentKeep: Double = 0.9
        /// Free reflections: off steel, and off springy terrain and bouncy patches.
        public static let steelRestitution: Double = 0.9
        public static let springyRestitution: Double = 1.0
        /// A pea is removed without a splat after this many terrain contacts.
        public static let maxContacts = 8
        /// Longest distance a pea moves between collision tests.
        public static let shotSubStep: Double = 6
        /// Shove of one pea before health and the kettle scale it.
        public static let knockback: Double = 200
        /// The muzzle is `pos + muzzleOffset + aimDirection * muzzleReach`.
        public static let muzzleOffset = Vec2(0, -4)
        public static let muzzleReach: Double = 16

        // MARK: Hits (spec 4.3)

        /// Extra knockback at zero health (0.5 = up to half again as far).
        public static let lowHealthKnock: Double = 0.5
        public static let maxKnock: Double = 750
        /// Upward part added to every knockback direction before it is normalised.
        public static let knockLift: Double = 0.45
        /// Share of the target's own velocity kept when hit.
        public static let knockKeep: Double = 0.3
        /// A grounded target always leaves the ground at least this share of the impulse upward.
        public static let knockGroundLift: Double = 0.35

        // MARK: Splats (spec 4.4, 2.3)

        public static let patchHalfWidth: Double = 14
        public static let patchLife: Double = 7
        public static let maxPatches = 16
        public static let maxPatchesPerOwner = 6
        /// A new splat this close to one of the same owner's on the same surface refreshes it.
        public static let patchRefresh: Double = 10

        public static let slipperyAccel: Double = 0.25
        public static let slipperyFriction: Double = 0.10
        public static let slickAccel: Double = 0.60
        public static let slickFriction: Double = 0.40
        public static let butterAccel: Double = 0.20
        public static let butterFriction: Double = 0.08
        public static let stickyRun: Double = 0.5
        public static let stickyRunTwo: Double = 0.4
        public static let stickyJump: Double = 0.7
        public static let jellyJump: Double = 1.3

        // MARK: Caps (spec 5.5)

        public static let maxShots = 48
        public static let maxShotsPerOwner = 16
        /// Peas per snapshot (nearest to any fighter first).
        public static let maxShotsSent = 24
        public static let maxBounces = 5
        public static let maxShotRadius: Double = 16
        public static let maxShotDamage: Double = 60
        public static let maxLegendaryDamage: Double = 80
        public static let maxShotSpeed: Double = 900
        public static let maxRecoil: Double = 420
        public static let minFireInterval: Double = 0.12
        public static let maxObjects = 10
        public static let maxLoose = 8
        public static let maxCrumbs = 8
        public static let maxPops = 8
        public static let maxShields = 3
        public static let maxHP: Double = 220
        public static let maxWeight: Double = 3
        public static let maxAirJumps = 3
        /// Pea ids count up to this and wrap.
        public static let maxShotID = 999
        /// Object serials count up to this and wrap (a `SurfaceRef` carries one in three digits).
        public static let maxObjectSerial = 999

        // MARK: Crumbs (spec 6.1)

        public static let crumbRadius: Double = 5
        public static let crumbLife: Double = 12
        public static let crumbPeas = 1
        public static let crumbHealth: Double = 4
        /// How fast a crumb drops until it rests on something.
        public static let crumbFallSpeed: Double = 220

        // MARK: Moving terrain (spec 6.1, 6.3)

        /// Tippables turn toward their loaded angle at this rate, and back to level at the slower one (rad/s).
        public static let tiltRate: Double = 80 * .pi / 180
        public static let tiltReturnRate: Double = 50 * .pi / 180
        public static let looseGravity: Double = 1500
        public static let rollFriction: Double = 90
        public static let slideFriction: Double = 500
        public static let soapFriction: Double = 60
        /// A walking fighter pushes a loose body toward this share of its speed, at `loosePushAccel / mass`.
        public static let loosePushFactor: Double = 0.8
        public static let loosePushAccel: Double = 600
        /// A pea adds `shot.vel * this * (radius / 5) * joltMul / mass` to a loose body.
        public static let loosePeaFactor: Double = 0.3
        /// Standing on a ball rolls it out from under you: `ax = -this * offset / mass`.
        public static let ballRollOut: Double = 30
        /// Share of speed a loose body keeps when it runs into a wall.
        public static let looseWallBounce: Double = 0.3
        /// A map's loose piece comes back at its home this long after falling off.
        public static let looseReturn: Double = 4
        /// A lander at this speed or more on one half of the spoon launches whoever is on the other half.
        public static let catapultMinSpeed: Double = 250
        public static let catapultBase: Double = 150
        public static let catapultFactor: Double = 1.25
        public static let catapultMax: Double = 760
        /// Standing on a crumbly plank takes one hit point per this many seconds.
        public static let crumblyStandTime: Double = 0.5

        /// A jolted tippable holds its snapped angle this long.
        public static let joltHold: Double = 0.3
        /// At strength 2 or more, bodies on the far half of a jolted tippable leave at this speed.
        public static let joltLaunch: Double = 300
        public static let joltLooseSpeed: Double = 200
        /// A pea that bounces or splats on a piece jolts that piece at `this * joltMul`.
        public static let peaJoltStrength: Double = 0.5
        /// A pea nudges a tippable this far per unit of strength (radians).
        public static let peaTiltNudge: Double = 4 * .pi / 180

        // MARK: Hazards (spec 6.2)

        public static let hobCycle: Double = 12
        public static let hobWarm: Double = 2
        public static let hobHot: Double = 4
        public static let hobDamage: Double = 12
        public static let hobHopSpeed: Double = 260
        public static let hobHopEvery: Double = 0.5
        public static let steamCycle: Double = 6
        public static let steamWisps: Double = 0.6
        public static let steamOn: Double = 2
        public static let steamWidth: Double = 28
        public static let steamHeight: Double = 150
        public static let steamLift: Double = 2600
        public static let steamDamage: Double = 8
        /// A pot lid rattles this far either way, this many times a second, while the steam under it is on.
        public static let lidRattle: Double = 8 * .pi / 180
        public static let lidRattleRate: Double = 3

        // MARK: Game rules the simulation applies (spec 4.3, 4.4, 5.1, 5.3, 5.5)

        /// Run speed while slowed (Sticky Syrup hits).
        public static let slowRunFactor: Double = 0.6
        /// Knockback taken while frozen.
        public static let frozenKnockMul: Double = 1.5
        /// Damage per second, per stack, to a rival touching a hot splat.
        public static let hotPatchDPS: Double = 8
        /// A rival landing on a bouncy splat faster than this is thrown back up.
        public static let jellyBounceMinSpeed: Double = 200
        public static let jellyBounceSpeed: Double = 320
        public static let jellyBounceStun: Double = 0.25
        /// A pea with a burst radius bursts for this share of its damage and knockback.
        public static let burstDamageShare: Double = 0.5
        public static let burstKnockShare: Double = 0.6
        /// Burst radius of a perk-made (gen 1) pea, as a share of the flicked one's.
        public static let burstGenOneRadius: Double = 0.6
        /// Angle between neighbouring pellets of one flick (radians).
        public static let pelletSpread: Double = 8 * .pi / 180
        /// A flick aimed further down than this kicks a grounded shooter into the air (Kickback Ladle).
        public static let recoilHopAngle: Double = 30 * .pi / 180
        /// The first pea leaves this long after the aim thumb goes down, so a drag has time to form.
        public static let firstFlickDelay: Double = 0.10
        /// A stuck pea (Egg Timer) pops after at most this long.
        public static let maxStuckTime: Double = 1.0
        /// Sniffer Sprout and the tap flick look for rivals within this distance.
        public static let homingRange: Double = 170
        /// Steps a pop stays in the snapshot (snapshots are unreliable; a pop must survive a lost one).
        public static let popSteps = 9
        /// Overlapping fighters drift apart at this speed.
        public static let pushApartSpeed: Double = 60
        public static let maxMagazine = 15
        public static let boardsPerOwner = 2
        public static let maxBoards = 6

        // MARK: Inputs (spec 8.2, 8.6)

        /// An input older than this (1 s of silence) counts as hands off.
        public static let inputTimeoutSteps = 30
        /// Inputs at most this far below the newest `seq` are late copies and are ignored; further below means the
        /// phone restarted its numbering, so it is accepted. Early on (newest `seq` under twice this) the window is
        /// half the newest `seq`, so a phone that restarts in the first seconds is not shut out.
        public static let staleInputWindow = 60
        /// A human seat that has sent no input at all this far into the first combat is marked as left (3 s).
        public static let silentSeatSteps = 90

        /// True when an input numbered `seq` is a late copy of something already handled, given the newest `seq`
        /// seen (`last`). Unnumbered inputs (0) are never stale.
        public static func isStale(seq: Int, last: Int) -> Bool {
            guard seq != 0, seq < last else { return false }
            return last - seq <= min(staleInputWindow, last / 2)
        }
    }

    /// Drop weights for perk offers (spec 5.2). One place to tune them.
    public enum OfferTuning {
        public static let cards = 3
        /// A player far behind is shown this many and picks two.
        public static let cardsWhenFarBehind = 4
        /// Round wins behind the leader that count as far behind.
        public static let farBehind = 2
        public static let pickSeconds: Double = 12
        /// Tier weights [common, uncommon, rare, legendary] by pick break: index 0 = the starter pick, n = after
        /// round n (the last row repeats).
        public static let base: [[Int]] = [
            [70, 30, 0, 0],
            [60, 32, 8, 0],
            [52, 34, 12, 2],
            [46, 36, 15, 3],
            [40, 37, 19, 4],
            [36, 37, 22, 5],
        ]
        /// Added to rare per round win behind (at most 3 counted).
        public static let rarePerWinBehind = 5
        /// Added to legendary per round win behind, from the break after round 2.
        public static let legendaryPerWinBehind = 3
        /// What is added above is taken from common, down to this.
        public static let minCommon = 20
        /// A player ahead of every rival: rare times this, legendary 0.
        public static let leaderRareFactor = 0.5
        public static let pityAfterDryOffers = 3
        /// Per-perk weight inside its tier unless the perk's row says otherwise.
        public static let defaultWeightInTier = 4
    }
}
