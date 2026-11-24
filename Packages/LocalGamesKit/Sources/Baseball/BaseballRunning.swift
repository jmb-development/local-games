import Foundation
import GameCore
import RealtimeKit
import AppUI

// MARK: - Base running: live runners you steer

/// **Base running** is live. Every runner is always on their way somewhere, or standing on a base: each has the
/// base they are heading for (`LiveRunner.target`), and the host moves them there at their running speed every
/// step. The phones draw them from the same numbers (`LiveRunner.spot(at:)`, the leg they are on: where they were,
/// when, and where to), so every phone shows the same runners, and nothing about a runner is decided before it
/// happens.
///
/// - **Who runs them**: one player on the batting side (`RunPlay.by`, chosen by `chooseRunBy`: on a side of two
///   whoever isn't batting, on a side of one the batter; a computer when there is no person). A computer runs its
///   runners through the same calls a phone sends (`BaseballBot`).
/// - **Run and Back** (`RunCall`): with no runner picked a call is for every runner. Run sends each one a base on
///   from where they are going (tap again: one more), Back sends them back to the last base they touched. A call
///   counts whenever it lands while the ball is live: a runner halfway to second can be sent back to first, then
///   on again. A picked runner (by the base they were last at, on the phone) gets the call alone; `RunCall.to`
///   sends them for one base. Nobody passes the runner ahead, and two runners never head for one base (home
///   aside): a call that would is not done for that runner.
/// - **What happens if nobody chooses**: the batter runs to first, a runner the batter pushes along (a force)
///   runs to the next base, and everyone else stays. On a fly a fielder can catch, the runners wait on their
///   bases; if it drops, forced runners go.
/// - **Outs, when they happen**: the ball is in a fielder's hand, in the air on a throw to a base, or held at a
///   base. When a throw gets to its base (`judgeArrival`), a runner forced there who isn't there yet is out, a
///   runner running to that base is tagged out, and a runner who left too early on a caught fly and is not back
///   on their bag is doubled off there. A runner who reaches the base while the throw is still on its way is safe
///   (a tie, within `runnerTie`, goes to the runner); one who runs into a base where the ball is already held is
///   tagged out. The Out or Safe goes on the play (`RunPlay.events`) at that moment, never before.
/// - **Covers**: an out at a base needs a fielder on it with the ball. From contact one fielder runs to each bag
///   (`LiveCovers`, by who plays the ball: the pitcher takes first when the first baseman has the ball). Nobody
///   holds the ball: a throw leaves at the fielder's release (`liveRelease`), lobbed a little softer to a cover
///   still on the way, who takes it on the run if it still beats them (`resolveLiveThrow`, `liveThrowArc`), so the
///   call is made with the cover on the bag and the ball never waits at an empty one. A bag nobody can get to in time is not
///   offered for a throw (`liveThrowTargets`), and every phone draws the same runs (`fielderPosition`).
/// - **Tag-ups**: a caught fly puts the batter out and sends every runner who was off their bag back to it
///   (`LiveRunner.retouch`); sent on before they get there, they touch the bag first and then go. A runner on
///   their bag at the catch can go at once.
/// - **Throws**: the fielder who has the ball throws to a base (the throw pad for a person, `bestLiveThrow` for a
///   computer). The runners keep running while it is picked. A person who hasn't picked when a sure out is about to
///   slip away gets the throw made for them then (`lastChance`), and one who never picks gets the best throw when
///   the pick's time is up. The ball flies there at `throwSpeed` and the call is made as it arrives. The fielder there may throw on once (`HitRecord.relayTo`): a person's own pick
///   (`openRelayPick`), or the fielder's when that gets someone. A fielder nearer the bag than its cover runs it
///   there (`liveCarry`). With nobody to get, nobody throws (`anyoneToGet`).
///   After that the ball is in: nobody may be sent on any more, only back.
/// - **The end**: once nobody is between bases and the fielding side has the ball (in a glove, not loose or in the
///   air) for `liveEndBeat` (`tagUpBeat` after a catch, time to decide on a tag-up), or on the third out, the play
///   is put on the board (`settleLive`): where everyone stands, the runs and the outs.
extension Baseball {
    // MARK: Release gate

    /// The one switch for shipping base running in App Store builds. Off: an App Store build's host opens no
    /// running play (`State.run` stays nil, nothing new goes on the wire) and turns calls away, so the game plays
    /// exactly as before. Xcode (DEBUG) and Labs builds always have it.
    public static let baseRunningInAppStoreBuilds = true

    /// Whether a build runs the runners: every test build, and App Store builds once `baseRunningInAppStoreBuilds`
    /// is on.
    public static func baseRunningOn(testBuild: Bool) -> Bool { testBuild || baseRunningInAppStoreBuilds }

    /// Whether this build runs the runners (`AppModel.isTestBuild` is the build-time Labs flag).
    public static let baseRunning: Bool = baseRunningOverride ?? baseRunningOn(testBuild: AppModel.isTestBuild)

    /// DEBUG builds only: `SPOONBALL_BASE_RUNNING=0` (or `1`) in the environment switches the gate for a whole test
    /// run, so the suites can be run both ways.
    static var baseRunningOverride: Bool? {
        #if DEBUG
        guard let flag = ProcessInfo.processInfo.environment["SPOONBALL_BASE_RUNNING"] else { return nil }
        return flag != "0"
        #else
        return nil
        #endif
    }

    // MARK: Tuning

    /// Seconds a runner in full stride takes from one base to the next (the old tag-up's run from third).
    public static let runnerLegSeconds = tagUpSeconds
    /// Bases a second in full stride.
    public static var runnerSpeed: Double { 1 / runnerLegSeconds }
    /// A runner reaching a base this long after the ball is still safe: a tie goes to the runner.
    public static let runnerTie = 0.08
    /// The most calls the host takes on one play.
    public static let runCallCap = 32
    /// A phone sends at most this many calls a second.
    public static let runSendRate = 5.0
    /// How far back the host lets a call take effect from when it landed (the phone's moment for it, no further
    /// back than this): a tap is where the thumb was, not the round trip later.
    public static let runCallReach = 0.3
    /// Once everyone is standing on a base and the fielding side has the ball, the play is over this much later.
    public static let liveEndBeat = 0.8
    /// After a catch in the air: long enough to decide on a tag-up.
    public static let tagUpBeat = 1.3
    /// With nothing more that can happen (nobody left on the bases, or the ball in and everyone standing): the play
    /// ends this soon (it used to wait out the full beat, a tag-up's after a fly caught with the bases empty).
    public static let quietEndBeat = 0.35
    /// Seconds a person has to pick the first throw (runners keep running meanwhile).
    public static let liveThrowWindow = 1.4
    /// After a wide (wild) throw, how long until a fielder has the ball at that base: it gets past them and rolls
    /// loose (it was 1.0 s, a throw just beside the bag).
    public static let wideRecover = 1.5
    /// The longest a live play can last (a safety net: it always ends well before).
    public static let liveLongest = 40.0
    /// How long a settled play stays up before the next pitch (the call reads).
    public static let liveSettle = 1.0
    /// The same on the third out: a beat longer, for "Out" and "Side retired" to read before the inning card (it
    /// cut in about as the out showed on the phone, which draws the play a little behind the host).
    public static let sideRetiredSettle = 1.4
    /// Seconds from the glove to the ball leaving an outfielder's hand: glove to hand, the crow hop and the throw
    /// (an infielder's is `throwRelease`). Short and the same every time: a fielder never holds the ball. (It was
    /// the release plus a 1.6 s "gather", 1.2 s with the rules table, which read as fielders hanging on to the
    /// ball; the extra bases it kept now come from the kid outfielder's arm, `outfieldArm`.)
    public static let outfieldRelease = 0.75
    /// The same with the rules table's plays (no real flight), whose outfield balls are fielded where they stopped,
    /// deeper and later than a real flight's (its `fieldTime` already has the fielder there and set): set so its
    /// runs a game come out about as real flight's (`BaseballFlightBalanceTests`).
    public static let rulesTableOutfieldRelease = 0.3
    /// A throw from the outfield (from farther than `infieldThrow` from the plate) carries at this share of
    /// `throwSpeed` (a kid's long throw loops high), at most `longThrowExtra` slower than a full-speed one. Live
    /// plays only (`liveThrowFlight`).
    public static let outfieldArm = 0.55
    /// An infielder's extra moment to grip a loose ball picked up off the grass before the throw (`liveRelease`):
    /// a bobble costs a scramble.
    public static let regrip = 0.6
    /// How far from the plate a throw still carries at full `throwSpeed` (field units): the infield.
    public static let infieldThrow = 40.0
    /// The most a throw from the outfield is slower than a full-speed one (seconds).
    public static let longThrowExtra = 0.65
    /// The most a throw is lobbed softer than a straight one to meet a cover not yet on the bag (seconds more in
    /// the air); a cover who is later still takes it on the way and carries it on (`HitRecord.throwHeld`).
    public static let softLob = 0.35
    /// A person with the ball and no out to be had anywhere (`ThrowChoice.targets` empty): the host throws it in for
    /// them this long after the pick opens (or the release, if later), rather than leave it in the hand for the
    /// whole pick (`liveThrowWindow`).
    public static let throwInWait = 0.8
    /// A tag takes this long: the throw caught on the bag and the glove put down on the runner. A runner sliding
    /// in this soon after the ball gets to the bag is safe (a force needs no tag: the foot on the bag is enough).
    /// It was 0.45 s: a runner was called safe with the ball plainly waiting in the glove at the bag for up to
    /// half a second (John: "beat by the throw and yet still safe"; in computer games 7 in 10 tag plays the drawn
    /// ball won by over 0.2 s were safe). Now within the drawn reach and sweep (`tagReach`), with room for the
    /// figure easing onto the bag a little behind the rules (`Follower.runner`, under 0.1 s): a runner the drawn
    /// ball clearly beat (by 0.2 s) is out, and one called safe touched as the glove came down.
    public static let tagSeconds = 0.12

    /// After a fielder misses a chance (a drop, a bobble, a ball by the glove), the soonest anyone has the ball
    /// again, seconds after the glove: the scramble. The old play called every miss a hit; real flight's bobbles
    /// often drop at the fielder's feet, which were thrown out at once without this (the youngest computers' runs
    /// a game fell to 1.2), and it is what keeps their games' runs with real flight near the rules table's
    /// (`BaseballFlightBalanceTests`).
    /// It was 2.5 s for everyone, which left the ball lying still at a fielder's feet with the fielder frozen for
    /// nearly two seconds (John's playtest: a comebacker he bobbled, then a batter who would have been out made
    /// second). Now a side a person fields (`HitRecord.quickPickup`) picks it up after this, and a person's tap
    /// throws it on the tap (`tapRelease`, no grip to wait out: about 1 s sooner than before in all). The aim is
    /// 0.65 s. It waited on the follow camera at 1.9 s (its pick-up shot framed the bases in time only from about
    /// 1.9 s), which held every loose ball at the fielder's feet (John, Nov 23: "the defence takes a while to get
    /// loose balls"). Now the play doesn't wait: the camera keeps up instead, its pull-out after a miss timed to
    /// end before the throw pick opens (`SpoonBallFraming.missPull`).
    public static let fumbleRecover = 0.75
    /// After a person's side misses a chance, the throw pick on the pick-up opens no sooner than this after the
    /// miss: the fielder has the ball at `fumbleRecover`, but the follow camera (speed-limited, no jolts) has the
    /// bases on screen only by about 1.5 s (`BaseballFollowCameraTests`: with the pick open at 1.0 s, eight plays of
    /// the sweep had a base off screen for up to 0.46 s). Still 0.6 s sooner than the old 2.15 s.
    public static let loosePickFloor = 1.55

    /// When the throw pick on a loose ball's pick-up opens (`livePickup` and `steeredThrowDelay`; for a person's
    /// side no sooner than `loosePickFloor` after the miss).
    public static func loosePickOpens(_ hit: HitRecord) -> Double {
        let opens = livePickup(hit) + steeredThrowDelay
        guard hit.quickPickup == true, let chance = hit.chance, hit.fielded == false else { return opens }
        return max(opens, chance.time + loosePickFloor)
    }

    /// A computer side's scramble after a missed chance (it was 2.5 s, then 1.9 s: John, Nov 23, "the computer is
    /// still slow to collect the ball and throw"). Now about as brisk as a person's side; the youngest computers'
    /// runs the long scramble kept are found elsewhere (see `CONTROLS-DESIGN.md`, `BaseballFlightBalanceTests`).
    public static let computerFumbleRecover = 0.75

    /// When a loose live ball is picked up (`stepLive`): when its fielder gets to it, and after a missed chance no
    /// sooner than `fumbleRecover` (a person's side) or `computerFumbleRecover` after the glove.
    public static func livePickup(_ hit: HitRecord) -> Double {
        guard let chance = hit.chance, hit.fielded == false else { return hit.fieldTime }
        return max(hit.fieldTime, chance.time + (hit.quickPickup == true ? fumbleRecover : computerFumbleRecover))
    }

    /// The soonest the fielder with the ball at `chance` can have it away, and the moment every live throw leaves
    /// (nobody holds the ball): glove to hand and the throw (`throwRelease` in the infield, `outfieldRelease`
    /// with the crow hop in the outfield); after a dive or a lay-out, once they are up (`diveUpAt`) and set
    /// (`diveThrowBeat`), so no throw leaves a fielder still on the grass.
    public static func liveRelease(_ chance: FieldChance) -> Double {
        var release = chance.time + releaseSeconds(fielder: chance.fielder, realFlight: chance.flight != nil)
        // An infielder picking a loose ball up off the grass (a bobble, a ball by the glove) has to get a grip on
        // it first.
        if chance.isPickup, chance.fielder < 6 { release += regrip }
        guard chance.dive || chance.layout != nil else { return release }
        return max(release, diveUpAt(chance) + diveThrowBeat)
    }

    /// Glove to release for `fielder` on a live play (`liveRelease`): the figure shows it as glove to hand, the
    /// step and the throw (`SpoonBallFigure.transfer`).
    public static func releaseSeconds(fielder: Int, realFlight: Bool = true) -> Double {
        fielder >= 6 ? (realFlight ? outfieldRelease : rulesTableOutfieldRelease) : throwRelease
    }

    /// Seconds a live play's throw from `from` to `base` is in the air with a straight throw: from the infield as
    /// `throwFlight`; from the outfield (past `infieldThrow` from the plate) at the kid arm's slower carry
    /// (`outfieldArm`, at most `longThrowExtra` more).
    public static func liveThrowFlight(from: Vec2, to base: Int) -> Double {
        let d = (basePosition(base) - from).length
        guard from.length > infieldThrow else { return max(0.3, d / throwSpeed) }
        // A really long one comes in on a hop: no slower than `longThrowExtra` over a full-speed throw.
        return max(0.3, d / throwSpeed + min(d / (throwSpeed * outfieldArm) - d / throwSpeed, longThrowExtra))
    }

    /// A live throw leaving at `leaves` from `from` for `base`, whose cover is on the bag at `on` (nil: nobody
    /// waits on): seconds in the air (straight, or lobbed up to `softLob` softer to arrive as the cover does) and
    /// when the cover is on the bag with it (later than the landing only when they take it on the way).
    static func liveThrowArc(from: Vec2, to base: Int, leaves: Double, coverOn on: Double?, carry: Double = 1)
        -> (flight: Double, held: Double) {
        let straight = liveThrowFlight(from: from, to: base) * carry
        guard let on, on.isFinite, on > leaves + straight else { return (straight, leaves + straight) }
        let flight = min(on - leaves, straight + softLob)
        return (flight, max(on, leaves + flight))
    }

    /// How close to too late the fielder throws on their own when nobody has picked (`stepLive`): a throw that
    /// still gets someone now but wouldn't this much later goes now.
    public static let lastChance = 0.1
    /// The most throws on one play: the first, the throw on from the base it went to, and more after that while
    /// someone can still be put out (`HitRecord.onward`; it was two, and the play stopped: John, Nov 23). A safety
    /// net: plays end sooner, with everyone on a bag.
    public static let liveThrows = 6

    /// Seconds from the cover having the throw on the bag to the ball leaving again on the throw on: catch, the
    /// foot on the bag, glove to hand and the throw (a six-year-old's pivot, drawn as one: `throwPose`). With the
    /// rules table `rulesTableTurn`, set so its double plays a chance turn about as often as real flight's. Tried
    /// at 0.5 to 0.9 s with the throws no longer held: double plays a chance at the youngest rose from 0.25 to
    /// 0.5 to 0.76, so the turn stays the kid's.
    static func relayTurn(realFlight: Bool) -> Double { realFlight ? realFlightTurn : rulesTableTurn }
    static let realFlightTurn = 1.0
    static let rulesTableTurn = 0.8
    /// The throw on at a runner trying for an extra base (a tag play: nobody forced there), from the catch on the
    /// bag: no pivot to make, just catch and throw. With only the kid's full turn (`relayTurn`) a runner who broke
    /// for second after the throw to first was never thrown out (John's playtest).
    public static let quickTurn = 0.5
    /// A person's own throw on (`ThrowChoice` reopened for the fielder with the ball on the bag): it leaves on their
    /// tap, never sooner than this after the catch on the bag (the pivot at second on a double play).
    public static let personTurn = 0.45
    /// How long a person has to pick the throw on.
    public static let relayWindow = 1.2
    /// A fielder with the ball this close to a bag (field units, to its cover spot) can run it there themselves
    /// rather than throw to the fielder covering it (`liveCaught`).
    public static let carryReach = 10.0
    /// A person's tapped throw leaves this long after the tap (the arm through), `resolveLiveThrow`.
    public static let tapRelease = 0.1

    // MARK: Wire types

    /// One choice from the player running the runners: the runners it is for (`runners`, one bit per runner by
    /// where they started the play: bit 0 the batter, bits 1...3 the base they stood on at the pitch; `all` for
    /// every one), Run (`go`) or Back, made at play-clock second `time`. `to`: send the picked runner for this base
    /// (1...4) instead. `seq` counts up through the play, so a call that arrives after a newer one is dropped.
    /// During the pitch a Run is a steal (`Steal`).
    public struct RunCall: Codable, Sendable, Hashable {
        public var pitch: Int
        public var seq: Int
        public var runners: Int
        public var go: Bool
        public var time: Double
        public var to: Int?
        enum CodingKeys: String, CodingKey { case pitch = "n", seq = "s", runners = "r", go = "g", time = "t", to = "b" }

        public init(pitch: Int, seq: Int, runners: Int, go: Bool, time: Double, to: Int? = nil) {
            self.pitch = pitch
            self.seq = seq
            self.runners = runners
            self.go = go
            self.time = Baseball.round(time, 3)
            self.to = to
        }

        /// A call for one runner (0 the batter, 1...3 the base they stood on).
        public init(pitch: Int, seq: Int, runner: Int, go: Bool, time: Double, to: Int? = nil) {
            self.init(pitch: pitch, seq: seq, runners: 1 << runner, go: go, time: time, to: to)
        }

        /// Whether runner `start` is one of the picked.
        public func has(_ start: Int) -> Bool { (0...3).contains(start) && runners & (1 << start) != 0 }
        /// Every runner (nothing picked).
        public static let all = 0b1111
    }

    /// One runner on a live play: the leg they are on. From `s` (bases along the path, 0 home ... 4 home again) at
    /// play-clock `at`, toward `target`, at full stride (`runnerSpeed`), or at `pace` until they reach the base after
    /// the one they started on (the break from the box or the bag); not before `depart` (the batter finishing the
    /// swing). `touched`: the last base they touched. `then`: once on `target`, on to this base (a runner sent on
    /// while they still had to get back to their bag). `retouch`: a fly was caught while they were off their bag
    /// (`start`): until they touch it again they can be doubled off. `out`: put out at that second, where they were.
    public struct LiveRunner: Codable, Sendable, Hashable {
        public var start: Int
        public var s: Double
        public var at: Double
        public var target: Int
        public var touched: Int
        public var depart: Double?
        public var pace: Double?
        public var then: Int?
        public var retouch: Bool?
        public var out: Double?
        /// The base they were going for before the latest Run or Back (`steered`), and the play-clock second that
        /// call took effect (`turned`): for `fielderReaction` after it the fielders still read them as going there
        /// (`fielderView`). Nobody throws on a call the runner hasn't acted on yet.
        public var was: Int?
        public var turned: Double?
        /// Their share of full stride on this leg (nil: full): a runner caught in a rundown jogs and jukes
        /// (`rundownStride`).
        public var jog: Double?
        enum CodingKeys: String, CodingKey {
            case start = "w", s, at = "t", target = "g", touched = "b", depart = "d", pace = "k", then = "n"
            case retouch = "r", out = "o", was = "p", turned = "c", jog = "j"
        }

        public init(start: Int, s: Double, at: Double = 0, target: Int, touched: Int? = nil, depart: Double? = nil,
                    pace: Double? = nil) {
            self.start = start
            self.s = Baseball.round(s, 4)
            self.at = Baseball.round(at, 3)
            self.target = target
            self.touched = touched ?? Int(floor(s + 1e-6))
            self.depart = depart
            self.pace = pace.map { Baseball.round($0, 4) }
        }

        /// The base they are finally going for (past `target` when they have to touch their bag first).
        public var goal: Int { then ?? target }
        /// Still running the bases: not out, not home.
        public var inPlay: Bool { out == nil && touched < 4 }
        /// Crossed the plate.
        public var scored: Bool { out == nil && touched >= 4 }
        /// When this leg gets going.
        var leaves: Double { max(at, depart ?? at) }
        /// Bases a second on this leg at full stride (`jog` of it in a rundown).
        var speed: Double { Baseball.runnerSpeed * (jog ?? 1) }

        /// Seconds from `leaves` to get from `s` to `x` on this leg (`x` between them and `target`).
        func timeTo(_ x: Double) -> Double {
            let goal = Double(target)
            guard goal > s else { return max(0, s - x) / speed }
            if let pace, pace > 1e-9, s < Double(start + 1) - 1e-9 {
                let edge = min(Double(start + 1), goal)
                if x <= edge { return max(0, x - s) / pace }
                return (edge - s) / pace + (x - edge) / speed
            }
            return max(0, x - s) / speed
        }

        /// Where on the base path at play-clock `t` (along this leg, standing once on `target`). Put out, they stop
        /// where they were at `out` (a close play's runner slides on in until the call, `closeCallBeat`).
        public func spot(at t: Double) -> Double {
            let t = out.map { min(t, $0) } ?? t
            let goal = Double(target)
            let run = t - leaves
            guard run > 0, abs(goal - s) > 1e-9 else { return s }
            if run >= timeTo(goal) { return goal }
            guard goal > s else { return s - speed * run }
            if let pace, pace > 1e-9, s < Double(start + 1) - 1e-9 {
                let edge = min(Double(start + 1), goal)
                let toEdge = (edge - s) / pace
                if run <= toEdge { return s + pace * run }
                return edge + (run - toEdge) * speed
            }
            return s + speed * run
        }

        /// Whether they are between bases (or on their way off one) at `t`.
        public func moving(at t: Double) -> Bool { out == nil && abs(spot(at: t) - Double(target)) > 1e-6 }

        /// On their base at `t`, as the rules count it: standing on it, or only stepping back onto it from a
        /// lead-off (nobody is thrown at for that).
        public func onBag(at t: Double) -> Bool {
            guard out == nil, target == touched, retouch != true else { return false }
            return abs(spot(at: t) - Double(touched)) <= Baseball.leadOff(base: touched) + 0.01
        }

        /// Running the bases at `t`: between bases, and not just stepping back from a lead-off.
        public func running(at t: Double) -> Bool { moving(at: t) && !onBag(at: t) }

        /// The next base they touch on this leg, and when (nil: standing, or out).
        func nextTouch() -> (base: Int, at: Double)? {
            guard out == nil, abs(Double(target) - s) > 1e-6 else { return nil }
            let base = Double(target) > s ? min(Int(floor(s + 1e-6)) + 1, target) : max(Int(ceil(s - 1e-6)) - 1, target)
            return (base, leaves + timeTo(Double(base)))
        }

        /// They touch `base` at `t`: on the bag, and the rest of the way from there.
        mutating func touch(_ base: Int, at t: Double) {
            s = Double(base)
            at = Baseball.round(t, 3)
            touched = base
            depart = nil
            if base >= start + 1 { pace = nil }
            if retouch == true, base == start { retouch = nil }
            if base == target, let next = then, retouch == nil {
                target = next
                then = nil
                pace = nil
            }
            if base >= 4 {
                target = 4
                then = nil
            }
        }

        /// The same runner at `t`, every base on the way touched (no outs: the host makes those).
        public func advanced(to t: Double) -> LiveRunner {
            var r = self
            var steps = 0
            while let next = r.nextTouch(), next.at <= t + 1e-9, steps < 12 {
                r.touch(next.base, at: next.at)
                steps += 1
            }
            return r
        }

        /// Advanced to `t`, with the leg starting over from where they are then (for a new target).
        func rebased(at t: Double) -> LiveRunner {
            var r = advanced(to: t)
            guard r.out == nil, t > r.at + 1e-9 else { return r }
            r.s = Baseball.round(r.spot(at: t), 4)
            r.at = Baseball.round(t, 3)
            if let depart = r.depart, depart <= r.at { r.depart = nil }
            return r
        }
    }

    /// An Out or a Safe on a live play, made when it happened: the runner (by where they started), the base, and
    /// the play-clock second.
    public struct RunEvent: Codable, Sendable, Hashable {
        public var start: Int
        public var base: Int
        public var out: Bool
        public var at: Double
        /// A tag play (nobody forced there: the glove had to go on the runner); nil a force.
        public var tag: Bool?
        /// A close play (`closePlay`): staged, the runner sliding and the tag sweeping at `made`, the call `at`
        /// a beat later (`closeCallBeat`).
        public var close: Bool?
        /// When ball and runner met at the bag on a close play (the call follows at `at`).
        public var made: Double?
        enum CodingKeys: String, CodingKey {
            case start = "w", base = "b", out = "o", at = "t", tag = "g", close = "c", made = "m"
        }

        public init(start: Int, base: Int, out: Bool, at: Double, tag: Bool = false, made: Double? = nil) {
            self.start = start
            self.base = base
            self.out = out
            self.at = Baseball.round(at, 3)
            self.tag = tag ? true : nil
            if let made {
                close = true
                self.made = Baseball.round(made, 3)
            }
        }

        /// The moment ball and runner met (a close play's `made`; otherwise the call).
        public var met: Double { made ?? at }
    }

    /// A live play: who runs the runners (`by`), the runners on base and the outs at the pitch, the moment a fly a
    /// fielder can catch reaches the glove (`hold`; nil on the ground), whether it was caught (`caughtAt`) or
    /// dropped, every runner (`runners`), the Outs and Safes so far (`events`), the last call seen (`seen`, so a
    /// phone drops one the host turned away), when it was put on the board (`done`), the runners who were stealing
    /// at the pitch (`steal`), and the host's own count of the throws made and judged.
    public struct RunPlay: Codable, Sendable, Hashable {
        public var by: PlayerID?
        public var bases: Int
        public var outs: Int
        public var hold: Double?
        public var caughtAt: Double?
        public var dropped: Bool?
        public var runners: [LiveRunner] = []
        public var events: [RunEvent]?
        public var seen: Int?
        public var done: Double?
        public var steal: Int?
        public var throwsMade: Int?
        public var judged: Int?
        /// When everyone was last seen standing with the ball held (host: the end's beat runs from here).
        public var calmSince: Double?
        /// How many calls the host has taken.
        public var calls: Int?
        /// The fielder playing the ball at contact: their teammates cover the bases (`covers`). Nil on a play from
        /// before covers were drawn (the old cover drawing then).
        public var ballFielder: Int?
        /// After a missed chance, the fielder who goes for the loose ball when it isn't `ballFielder`, and the
        /// play-clock second they go (the miss): if they were covering a bag, someone else takes it.
        public var pickupFielder: Int?
        public var pickupFrom: Double?
        /// When the throw on from the bag was offered to a person (`openRelayPick`; once a play).
        public var relayOffered: Double?
        /// The throw on from the bag, being picked by a person (`openRelayPick`): its bases (stars where it gets
        /// someone), the base it goes to if they don't pick, and its window. Kept here, not as the view's
        /// `throwChoice` (the first throw's, which the camera frames as the catch's), so the camera frames it
        /// only when it means to (`Baseball.relayPickBase` says where the ball is). Nil otherwise.
        public var relayPick: ThrowChoice?
        /// The base the batter was going for as the first throw left (`resolveLiveThrow`): a base past it was taken
        /// on the throw, not hit (`liveKind`, `playWords`).
        public var batterBase: Int?
        /// The runners (bits by where they started, as `RunCall.runners`) the player running them has steered with
        /// a Run or a Back this play: the rest run themselves (`autoRun`, the computer's judgement) while
        /// `autoOn` is set. Nil: nobody steered yet.
        public var steered: Int?
        /// The runners run themselves unless steered (`autoRun`): set for a person's runners.
        public var autoOn: Bool?
        /// Close calls decided but not yet made (`closePlay`): each goes on `events` at its `at`, a beat after the
        /// slide and the tag, so every phone stages the play before the call.
        public var calling: [RunEvent]?
        /// A runner caught between bases with the ball ahead of them (`Rundown`).
        public var rundown: Rundown?
        enum CodingKeys: String, CodingKey {
            case by, bases = "b", outs = "o", hold = "h", caughtAt = "ca", dropped = "dr", runners = "rr"
            case events = "ev", seen = "sq", done = "x", steal = "st", throwsMade = "tw", judged = "jd"
            case calmSince = "cs", calls = "cl", ballFielder = "bf", pickupFielder = "pf", pickupFrom = "pt"
            case relayOffered = "ro", steered = "sr", autoOn = "au", batterBase = "bb", relayPick = "rk"
            case calling = "cg", rundown = "rd"
        }

        /// The rundown still on (nil: none, or it is over).
        public var liveRundown: Rundown? { rundown.flatMap { $0.over == nil ? $0 : nil } }

        /// Whether runner `start` runs on their own now (auto base running, `autoRun`): the player's runners do
        /// until a Run or Back for them overrides it for the rest of the play. False for a computer's runners
        /// (it sends its own calls) and with auto running off.
        public func onAuto(_ start: Int) -> Bool { autoOn == true && (steered ?? 0) & (1 << start) == 0 }

        /// Someone can still be put out, from the legs as sent (no clock needed): a runner on their way somewhere
        /// (the batter to first, a runner sent on or back) or off their bag after a catch. Nobody: no throw pad and
        /// no throw for anyone (a fly caught with the bases empty, everyone standing on a bag).
        public var anyoneToGet: Bool {
            runners.contains { $0.inPlay && ($0.target != $0.touched || $0.then != nil || $0.retouch == true) }
        }

        /// Who covers each bag on this play, and when they are on it (nil: an old play, with no `ballFielder`).
        public var covers: LiveCovers? {
            ballFielder.map { LiveCovers(ball: $0, pickup: pickupFielder, pickupFrom: pickupFrom ?? 0, done: done) }
        }

        public init(by: PlayerID?, bases: Int, outs: Int, hold: Double?) {
            self.by = by
            self.bases = bases
            self.outs = outs
            self.hold = hold.map { Baseball.round($0, 2) }
        }

        /// The fly was caught: the batter is out on it.
        public var caught: Bool { caughtAt != nil }
        /// A fly is still in the air: runners wait on their bags for it.
        public var flyUp: Bool { hold != nil && caughtAt == nil && dropped != true }
        /// Whether runner `start` (0 the batter) is in this play.
        public func has(_ start: Int) -> Bool { start == 0 || (1...3).contains(start) && bases & (1 << (start - 1)) != 0 }
        /// The runner who started at `start`.
        public func index(_ start: Int) -> Int? { runners.firstIndex { $0.start == start } }
        /// Every runner at `t` (bases on the way touched).
        public func runners(at t: Double) -> [LiveRunner] { runners.map { $0.advanced(to: t) } }
        /// Outs made on the play so far.
        public var outsMade: Int { runners.filter { $0.out != nil }.count }
        /// No more throws: the ball is in, and nobody may be sent on.
        public var ballIn: Bool { (throwsMade ?? 0) >= Baseball.liveThrows }
    }

    /// **Covering the bases** on a live play: an out at a bag needs a fielder on it with the ball. From contact,
    /// one fielder heads for each bag (`liveCoverer`, by who plays the ball) and runs there at fielder speed
    /// (`liveCoverAt`); a throw is held on the bag no sooner than the cover is on it (`onBag`): one that would
    /// beat them is lobbed softer or taken on the way (`resolveLiveThrow`), never held in the thrower's hand. If the fielder sent for a loose ball after a miss was covering a bag, the pitcher
    /// takes it from the miss when free; otherwise that bag is open (`onBag` nil: no out can be made there, and
    /// no throw goes there for one). Every phone draws the same runs (`position`), from the play alone.
    public struct LiveCovers: Sendable, Hashable {
        public var ball: Int
        public var pickup: Int?
        public var pickupFrom: Double
        /// When the play was put on the board (`RunPlay.done`): the covers jog back from then.
        public var done: Double? = nil

        /// The fielder covering `base` (1 ... 4) and the play-clock second they set off for it; nil: nobody.
        public func cover(_ base: Int) -> (fielder: Int, setOff: Double)? {
            let c = Baseball.liveCoverer(of: base, ball: ball)
            guard let pickup, c == pickup else { return (c, 0) }
            // Their cover went for the ball: the pitcher, if free.
            let pitcherFree = ball != 0 && pickup != 0
                && !(1...4).contains { Baseball.liveCoverer(of: $0, ball: ball) == 0 }
            return pitcherFree ? (0, pickupFrom) : nil
        }

        /// When the fielder covering `base` is on the bag (nil: nobody covers it).
        public func onBag(_ base: Int) -> Double? {
            guard (1...4).contains(base), let c = cover(base) else { return nil }
            let d = (Baseball.coverSpot(base) - Baseball.fielderHomes[c.fielder]).length
            return c.setOff + Baseball.coverReaction + Baseball.coverRunSeconds(d)
        }

        /// Where fielder `index` is at `time` if they cover a bag (nil: they don't): on their run to it, on it, and
        /// once the play is over (`done`) jogging back toward their spot (`coverJog`), so nobody stands on a bag
        /// waiting for the next pitch.
        public func position(_ index: Int, at time: Double) -> Vec2? {
            guard index != ball, index != pickup,
                  let base = (1...4).first(where: { cover($0)?.fielder == index }), let c = cover(base) else {
                return nil
            }
            let from = Baseball.fielderHomes[index], to = Baseball.coverSpot(base)
            func onTheWay(_ t: Double) -> Vec2 {
                let d = (to - from).length
                guard d > 1e-9 else { return to }
                let run = Baseball.coverRunDistance(d, after: t - c.setOff - Baseball.coverReaction)
                return from + (to - from) * (run / d)
            }
            guard let done, time > done else { return onTheWay(time) }
            let at = onTheWay(done)
            let back = (from - at).length
            guard back > 1e-9 else { return from }
            let jog = Baseball.coverRunDistance(back, after: time - done, speed: Baseball.fielderSpeed * Baseball.coverJog)
            return at + (from - at) * (jog / back)
        }
    }

    /// When a ball thrown to `base` is caught there on `run`: as it gets there (`arrive`), or once the cover is on
    /// the bag if that is later. Infinity: nobody covers it (no out there). An old play (no covers): `arrive`.
    public static func caughtAt(_ run: RunPlay, base: Int, arrive: Double) -> Double {
        guard let covers = run.covers else { return arrive }
        guard let on = covers.onBag(base) else { return .infinity }
        return max(arrive, on)
    }

    /// Whether a throw to `base` leaving now (`LiveBall`, `at`) would still get someone, the cover's run counted:
    /// for the throw pad to show a lit base that no longer would as spent (the pad offers only bases that did,
    /// `liveThrowTargets`, and a base never leaves it).
    public static func liveThrowGetsOut(_ view: PublicView, base: Int, at t: Double) -> Bool {
        guard let run = view.run, let ball = liveBall(chance: view.chance, choice: view.throwChoice, hit: view.hit,
                                                      run: run, at: t) else { return false }
        let arrive = liveCaught(run, from: ball.from, leaves: ball.leaves, to: base, fielder: view.chance?.fielder).at
        return arrive.isFinite && outsOnArrival(run, base: base, at: arrive) > 0
    }

    /// One runner as the phones draw and run them (`runnerSpots`): where they are on the base path (`s`), the base
    /// they are heading for (`target`, or the one they go for after touching their bag), the last base they
    /// touched, whether they are out, waiting on their bag for a fly (`holding`), or have to get back to their bag
    /// after a catch (`retouch`).
    public struct RunnerSpot: Sendable, Hashable {
        public var start: Int
        public var s: Double
        public var target: Int
        public var touched: Int
        public var out = false
        /// Seconds since the host put them out (nil: not out): how far the drawn runner has faded (`outFade`).
        public var outFor: Double?
        public var holding = false
        public var retouch = false

        /// On the way somewhere (not standing on a base).
        public var moving: Bool { !out && abs(s - Double(target)) > 1e-6 }
        /// Crossed the plate.
        public var scored: Bool { !out && touched >= 4 }
        /// The last base touched (the base the phone's picker shows them at).
        public var lastBase: Int { touched }
    }

    // MARK: The runners at the crack of the spoon

    /// Every runner as the ball leaves the spoon: the batter off for first once the swing is done (`trotStart`),
    /// timed to touch it at `runnerToFirst`; a runner the batter pushes along off for the next base, timed to get
    /// there when the batter gets to first (as the old force plays had it); everyone else back to their bag. On a
    /// fly a fielder can catch (`hold`) nobody but the batter goes until it comes down.
    public static func contactRunners(bases: Int, hold: Bool) -> [LiveRunner] {
        var runners = [LiveRunner(start: 0, s: 0, target: 1, depart: trotStart,
                                  pace: 1 / max(0.5, runnerToFirst - trotStart))]
        var forced = true
        for base in 1...3 {
            guard bases & (1 << (base - 1)) != 0 else {
                forced = false
                continue
            }
            let s = Double(base) + leadOff(base: base)
            if forced && !hold {
                runners.append(LiveRunner(start: base, s: s, target: base + 1, touched: base,
                                          pace: (Double(base + 1) - s) / max(0.5, runnerToFirst)))
            } else {
                runners.append(LiveRunner(start: base, s: s, target: base, touched: base))
            }
        }
        return runners
    }

    /// A fresh live play for the bases and the outs at the pitch (the camera's guess at my own hit uses it too).
    public static func contactRun(bases: Int, outs: Int = 0, hold: Double?, by: PlayerID? = nil) -> RunPlay {
        var run = RunPlay(by: by, bases: bases, outs: outs, hold: hold)
        run.runners = contactRunners(bases: bases, hold: hold != nil)
        return run
    }

    // MARK: The rules, pure (the host, the phones and the computers share these)

    /// The base runner `i` is forced to (nil: not forced): the batter to first until they touch it; a runner on
    /// base when the batter is still running and every runner behind them is too (all bases behind them were full
    /// at the pitch), until they get there, and no fly was caught.
    static func forcedTo(_ run: RunPlay, _ i: Int) -> Int? {
        let r = run.runners[i]
        // The batter is forced to first (a throw there needs no tag) until they touch it.
        if r.start == 0 { return r.out == nil && !run.caught && r.touched < 1 ? 1 : nil }
        guard r.out == nil, !run.caught, !run.flyUp, r.touched < r.start + 1 else { return nil }
        for behind in 0..<r.start {
            guard let j = run.index(behind), run.runners[j].out == nil else { return nil }
        }
        return r.start + 1
    }

    /// The bases a throw could get someone at, at `t`: where every runner on their way is heading (and the base
    /// they go for after it), the base each forced runner must reach, and each runner's own bag while they still
    /// have to touch it after a catch.
    public static func liveTargets(_ run: RunPlay, at t: Double) -> [Int] {
        var at = run
        at.runners = run.runners(at: t)
        var bases = Set<Int>()
        for (i, r) in at.runners.enumerated() where r.inPlay {
            if r.running(at: t) { bases.insert(r.target) }
            if r.goal != r.target { bases.insert(r.goal) }
            if let forced = forcedTo(at, i) { bases.insert(forced) }
            if r.retouch == true { bases.insert(r.start) }
        }
        return bases.filter { (1...4).contains($0) }.sorted()
    }

    /// Who a ball reaching `base` at `t` puts out (by index), with the runners as they are then: a runner forced
    /// there who hasn't got there, a runner on their way to it, a runner caught off their bag after a catch.
    static func outsAt(_ run: RunPlay, base: Int, at t: Double) -> [Int] {
        var out: [Int] = []
        for (i, r) in run.runners.enumerated() where r.inPlay {
            let p = r.at <= t ? r.spot(at: t) : r.s
            let there = abs(p - Double(base)) < 1e-6 || (r.touched == base && r.onBag(at: max(t, r.at)))
            if let forced = forcedTo(run, i), forced == base, !there {
                out.append(i)
            } else if (r.target == base || (r.retouch == true && r.start == base)), !there {
                // A tag: they are out only if still short of the bag once the tag is on (`tagSeconds`).
                var tagged = r
                if tagged.at <= t { tagged = tagged.rebased(at: t) }
                let reach = tagged.target == base ? tagged.leaves + tagged.timeTo(Double(base)) : .infinity
                if reach > t + tagSeconds { out.append(i) }
            }
        }
        return out
    }

    /// How many runners a ball reaching `base` at `t` would put out, if nobody changes their mind before then.
    static func outsOnArrival(_ run: RunPlay, base: Int, at t: Double) -> Int {
        var then = run
        then.runners = run.runners(at: t + runnerTie)
        return outsAt(then, base: base, at: t).count
    }

    /// How many runners a throw to `base` from `from` leaving at `leaves` would put out, caught there as it arrives
    /// or once the cover is on the bag (`caughtAt`): none at a bag nobody covers.
    static func throwOuts(_ run: RunPlay, from: Vec2, leaves: Double, to base: Int, fielder: Int? = nil) -> Int {
        let caught = liveCaught(run, from: from, leaves: leaves, to: base, fielder: fielder).at
        return caught.isFinite ? outsOnArrival(run, base: base, at: caught) : 0
    }

    /// When the ball is held on `base` (the call): thrown from `from` leaving at `leaves` into the cover's glove
    /// (`caughtAt`), or, when `fielder` (the one with the ball) is nearer the bag than that, run there by them
    /// (`liveCarry`, `carried`). Infinity: nobody can hold it there.
    public static func liveCaught(_ run: RunPlay, from: Vec2, leaves: Double, to base: Int,
                                  fielder: Int? = nil) -> (at: Double, carried: Bool) {
        let thrown = caughtAt(run, base: base, arrive: leaves + liveThrowFlight(from: from, to: base))
        guard let fielder, let carry = liveCarry(run, from: from, leaves: leaves, to: base, fielder: fielder),
              carry <= thrown + 1e-9 else { return (thrown, false) }
        return (carry, true)
    }

    /// When fielder `fielder`, with the ball at `from` from `leaves`, is on `base` with it if they run it there
    /// themselves (nil: too far, `carryReach`, or it is their own bag to cover anyway): a first baseman fielding a
    /// grounder a few steps off the bag takes it unassisted rather than lob it to the pitcher still running over.
    static func liveCarry(_ run: RunPlay, from: Vec2, leaves: Double, to base: Int, fielder: Int) -> Double? {
        guard (1...4).contains(base), let covers = run.covers, covers.cover(base)?.fielder != fielder else { return nil }
        let d = (coverSpot(base) - from).length
        guard d <= carryReach else { return nil }
        return leaves + max(d / fielderSpeed, 0.15)
    }

    /// The bases worth a throw from `from` with the ball leaving at `leaves`: of the bases a throw could matter at
    /// (`liveTargets`), the ones where it would get someone if nobody changes their mind, the cover's run to the
    /// bag counted (a throw to a bag nobody can cover in time is not offered). What the throw pad lights and the
    /// camera frames.
    public static func liveThrowTargets(_ run: RunPlay, from: Vec2, leaves: Double, fielder: Int? = nil) -> [Int] {
        liveTargets(run, at: leaves).filter { throwOuts(run, from: from, leaves: leaves, to: $0, fielder: fielder) > 0 }
    }

    /// The best base to throw to from `from` with the ball leaving at `leaves`: the most outs, the lead runner's
    /// base on a tie (the cover's run counted). Nil when no throw would get anyone.
    public static func bestLiveThrow(_ run: RunPlay, from: Vec2, leaves: Double, fielder: Int? = nil) -> Int? {
        var best: (value: Double, base: Int)?
        for base in liveTargets(run, at: leaves) {
            let outs = throwOuts(run, from: from, leaves: leaves, to: base, fielder: fielder)
            guard outs > 0 else { continue }
            let value = Double(outs) * 10 + Double(base)
            if best.map({ value > $0.value }) ?? true { best = (value, base) }
        }
        return best?.base
    }

    /// Whether a throw in that gets nobody (`throwInBase`) is worth making from `from`: only from the outfield
    /// (past `infieldThrow`), where a ball left in the hand lets runners take another base. An infielder with
    /// nobody to get keeps the ball: in John's playtest a shortstop who had bobbled a grounder picked it up with
    /// the batter safe at first and threw it to an empty second anyway, and his Run then sent the batter into a
    /// throw already on its way. If a runner then breaks, a throw that gets them is made then.
    public static func throwInUseful(from: Vec2) -> Bool { from.length > infieldThrow }

    /// Where the ball goes when no throw gets anyone: in to the base the lead runner is running to, or the one
    /// ahead of the lead runner standing (second when only the batter is on), so nobody takes another base on a
    /// ball left in an outfielder's hand (`throwInUseful`). A bag with a cover on it (`LiveCovers`), the nearest
    /// one below if that one has nobody.
    /// From `from`: not to a base its runner will be on long before the ball (`throwInLate`): ahead of the next
    /// runner back instead (the outfielder used to throw home behind a run that had long scored).
    public static func throwInBase(_ run: RunPlay, at t: Double, from: Vec2? = nil) -> Int {
        var lead = 1
        var goals: [Int] = []
        for r in run.runners(at: t) where r.inPlay {
            let goal = r.running(at: t) ? r.goal : r.touched + 1
            lead = max(lead, goal)
            goals.append(min(max(goal, 2), 4))
        }
        if let from, let covers = run.covers {
            // The most advanced base a runner is going for that the ball still gets to in time to matter.
            for base in Set(goals).sorted(by: >) where covers.onBag(base) != nil {
                let held = caughtAt(run, base: base, arrive: t + liveThrowFlight(from: from, to: base))
                let reach = run.runners(at: t).filter { $0.inPlay && $0.goal == base }
                    .map { reachTime($0, base: base) }.min() ?? .infinity
                if !reach.isFinite || held - reach < throwInLate { return base }
            }
            // Too late everywhere: in to the base ahead of the runner furthest back.
            if let trailing = goals.min(), covers.onBag(trailing) != nil { return trailing }
        }
        let want = min(max(lead, 2), 4)
        guard let covers = run.covers else { return want }
        for base in stride(from: want, through: 1, by: -1) where covers.onBag(base) != nil { return base }
        return (want...4).first { covers.onBag($0) != nil } ?? want
    }

    /// Where the next throw can come from and when it can leave (nil: none can, or not yet known: a fly still in
    /// the air, or the ball already in). With `inFlight`, the throw in the air now: its base and when it gets there.
    public struct LiveBall: Sendable, Hashable {
        public var from: Vec2
        public var leaves: Double
        public var inFlight: (base: Int, arrive: Double)?

        public static func == (a: LiveBall, b: LiveBall) -> Bool {
            a.from == b.from && a.leaves == b.leaves && a.inFlight?.base == b.inFlight?.base
                && a.inFlight?.arrive == b.inFlight?.arrive
        }
        public func hash(into hasher: inout Hasher) {
            hasher.combine(leaves)
            hasher.combine(inFlight?.base)
        }

        /// When a throw from here gets to `base` (the one in the air, if it is going there).
        public func arrival(at base: Int) -> Double {
            if let inFlight, inFlight.base == base { return inFlight.arrive }
            return leaves + Baseball.liveThrowFlight(from: from, to: base)
        }
    }

    /// The ball on a live play at `t` (the same on the host, the phones and the computers): the fielder's chance
    /// (on the ground, or caught), a throw being picked, a loose ball until it is picked up, a throw in the air.
    public static func liveBall(chance: FieldChance?, choice: ThrowChoice?, hit: HitRecord?, run: RunPlay,
                                at t: Double) -> LiveBall? {
        guard run.done == nil else { return nil }
        if let chance {
            // A fly still up (the ball is held once caught, with or without a pick open).
            if run.flyUp || (choice == nil && chance.hang > 0 && run.caughtAt == nil) { return nil }
            let earliest = liveRelease(chance)
            return LiveBall(from: chance.point, leaves: max(t, earliest))
        }
        guard let hit else { return nil }
        guard let plan = throwTimeline(hit) else {
            let pickup = FieldChance(fielder: hit.fielder, x: hit.fieldX, y: hit.fieldY, time: livePickup(hit),
                                     window: 0, hang: 0, dive: false, flight: hit.flightLaunch)
            return LiveBall(from: Vec2(hit.fieldX, hit.fieldY), leaves: max(t, liveRelease(pickup)))
        }
        guard !run.ballIn, let last = plan.legs.last else { return nil }
        // From the bag the last throw went to: a runner going on is thrown at quickly (`quickTurn`; a person's own
        // throw on, `personTurn`), a wild one once it is run down.
        let turn = quickTurn + (last.miss == nil ? 0 : wideRecover)
        return LiveBall(from: basePosition(last.base), leaves: max(t, last.caught + turn),
                        inFlight: t < last.caught ? (last.base, last.caught) : nil)
    }

    /// Where a ball held on a throw play is at `t` (nil: not at a bag: in the air, or still in the fielder's hand).
    static func heldBase(_ hit: HitRecord?, at t: Double) -> Int? {
        guard let hit, let plan = throwTimeline(hit) else { return nil }
        // Held from a tie's worth after the ball got there (a runner within the tie made it first), on the bag the
        // latest throw went to; nowhere while a throw is in the air.
        let legs = plan.legs
        guard let leg = legs.last(where: { t >= $0.start }) ?? legs.first else { return nil }
        return t >= leg.caught + tagSeconds + (leg.miss == nil ? 0 : wideRecover) ? leg.base : nil
    }

    /// The leg of a throw in the air at `t` (its base), nil when none is.
    static func throwInFlight(_ hit: HitRecord?, at t: Double) -> Int? {
        guard let hit, let plan = throwTimeline(hit), let leg = plan.legs.last(where: { t >= $0.start }),
              leg.miss == nil else { return nil }
        return t < leg.caught + tagSeconds ? leg.base : nil
    }

    /// A Run or a Back (or a send for one base) for runner `i` of `run` at `t` (already walked there): the
    /// runner's new leg, or nil when it can't be done now.
    static func steered(_ run: RunPlay, _ i: Int, go: Bool, to: Int?, at t: Double) -> LiveRunner? {
        var r = run.runners[i].rebased(at: t)
        guard r.inPlay else { return nil }
        let p = r.s
        let goal = r.goal
        // What the fielders read them as going for now (an earlier call they haven't seen yet: still the old).
        let seenGoal = r.turned.map { t < $0 + fielderReaction } == true ? (r.was ?? goal) : goal
        let caught = run.liveRundown.map { $0.start == r.start } == true ? run.liveRundown : nil
        let heading = Double(goal) > p + 1e-6 ? 1 : Double(goal) < p - 1e-6 ? -1 : 0
        var want: Int
        if let to {
            want = to
        } else if go {
            want = heading > 0 ? goal + 1 : Int(floor(p + 1e-6)) + 1
        } else {
            // Back to the last base behind them: only for a runner going on.
            guard heading > 0 else { return nil }
            want = Int(floor(p + 1e-6))
        }
        let forward = Double(want) > p + 1e-6
        guard (1...4).contains(want), want != goal else { return nil }
        // In a rundown: only between its two bags (Run for the one ahead, Back for the one behind).
        if let caught, !(caught.low...caught.high).contains(want) { return nil }
        // The ball is in: nobody goes on any more (a runner in a rundown still runs for either bag).
        if forward, run.ballIn, caught == nil { return nil }
        // Down in a slide on a close play still being called: up and on only once the call is made.
        if forward, (run.calling ?? []).contains(where: { $0.start == r.start && !$0.out }) { return nil }
        // The batter never heads back home.
        if r.start == 0, want < 1 { return nil }
        // Nobody passes the runner ahead or heads for their base (home holds everyone).
        if let lead = run.runners.indices.first(where: { $0 > i && run.runners[$0].inPlay }) {
            let ahead = run.runners[lead].advanced(to: t).goal
            if !(want < ahead || (want == 4 && ahead == 4)) { return nil }
        }
        // Nobody backs into the base the runner behind is heading for. While a fly is up the batter alone may
        // still be headed there too: a catch puts the batter out, a drop sends this runner on (`resolveLiveCatch`).
        if let back = run.runners.indices.last(where: { $0 < i && run.runners[$0].inPlay }) {
            let behind = run.runners[back].advanced(to: t).goal
            let batterOnAFly = run.flyUp && run.runners[back].start == 0 && want == behind
            if !(want > behind || (want == 4 && behind == 4) || batterOnAFly) { return nil }
        }
        let wasForward = heading > 0
        if r.retouch == true, abs(p - Double(r.start)) > 1e-6, forward {
            // Still has to touch their bag after the catch: back to it first, then on.
            r.target = r.start
            r.then = want
        } else {
            if r.retouch == true, abs(p - Double(r.start)) <= 1e-6 { r.retouch = nil }
            r.target = want
            r.then = nil
        }
        if forward != wasForward || !forward { r.pace = nil }
        // Back to a bag they touched and are only rounding (`roundStep` past it): they are back on it now, so a Back
        // never turns a sure safe into an out (John's playtest: safe at second, rounding it for third, Back, tagged).
        if !forward, to == nil, r.retouch != true, r.touched == want, p - Double(want) <= roundStep + 1e-9 {
            r.s = Double(want)
            r.at = round(t, 3)
            r.depart = nil
        }
        r.was = seenGoal
        r.turned = round(t, 3)
        return r
    }

    /// How far past a bag (bases) a runner rounding it is still on it for a Back (`steered`): a step or two.
    public static let roundStep = 0.3

    /// The runners of `run` after `call` at `t` (Run lead runner first, so the ones behind can follow; Back the
    /// trailing one first): which ones it moved (by start, their new goal). Empty: it does nothing now.
    static func applyCall(_ run: inout RunPlay, _ call: RunCall, at t: Double) -> [Int: Int] {
        var moved: [Int: Int] = [:]
        let order = call.go || call.to != nil ? Array(run.runners.indices.reversed()) : Array(run.runners.indices)
        for i in order where call.has(run.runners[i].start) {
            guard let leg = steered(run, i, go: call.go, to: call.to, at: max(t, run.runners[i].at)) else { continue }
            run.runners[i] = leg
            moved[leg.start] = leg.goal
        }
        return moved
    }

    /// What a call would do now, without making it: by runner, the base it sends them for. Empty: nothing.
    public static func liveChoices(_ run: RunPlay, extra: [RunCall] = [], runners mask: Int, go: Bool, to: Int? = nil,
                                   pitch: Int, at t: Double) -> [Int: Int] {
        var after = predicted(run, extra: extra)
        let call = RunCall(pitch: pitch, seq: Int.max, runners: mask, go: go, time: t, to: to)
        return applyCall(&after, call, at: t)
    }

    /// `run` with a phone's own calls the host hasn't shown back yet (`extra`) made on it, each at its moment.
    public static func predicted(_ run: RunPlay, extra: [RunCall]) -> RunPlay {
        guard run.done == nil, !extra.isEmpty else { return run }
        var after = run
        for call in extra.sorted(by: { $0.seq < $1.seq }) {
            _ = applyCall(&after, call, at: call.time)
        }
        return after
    }

    /// How much time runner `start` would have to spare getting to `base` if sent there now, against a throw
    /// from `ball` (seconds; below `-runnerTie` they would be out). Nil when they can't be sent there.
    public static func liveRunMargin(_ run: RunPlay, ball: LiveBall, runner start: Int, to base: Int,
                                     at t: Double) -> Double? {
        guard let i = run.index(start) else { return nil }
        let r: LiveRunner
        if run.runners[i].advanced(to: t).goal == base {
            r = run.runners[i].advanced(to: t)
        } else {
            guard let leg = steered(run, i, go: true, to: base, at: t) else { return nil }
            r = leg
        }
        var reach = r.leaves + r.timeTo(Double(r.target))
        if r.target != base {
            var on = r
            on.touch(r.target, at: reach)
            reach = on.leaves + on.timeTo(Double(base))
        }
        // Going on is a tag play (the force is only to the next base, and the runner takes that anyway), made once
        // the ball is there and so is the fielder covering it.
        return caughtAt(run, base: base, arrive: ball.arrival(at: base)) + tagSeconds - reach
    }

    // MARK: Who runs them

    /// Who runs the batting side's runners (the runner controls), as in the big console baseball games: on a side
    /// of two, whoever isn't batting (teammates take turns at bat, so the controls swap with them); on a side of
    /// one (one on one, or the lone player of two against one), the batter. A person always comes before a
    /// computer player: a waiting person first, then the batter if they are a person, and only then a computer
    /// (the waiting one, else the batter), so a computer teammate never takes the controls from a person on its
    /// side. Nil when base running is off in this match. The one place this is decided: extend it here.
    static func chooseRunBy(_ state: State) -> PlayerID? {
        guard state.runOn, state.teams.indices.contains(state.half) else { return nil }
        let team = present(state.teams[state.half], state)
        guard !team.isEmpty else { return nil }
        let batter = state.batter.flatMap { team.contains($0) ? $0 : nil }
        let waiting = team.filter { $0 != batter }
        let isPerson = { (id: PlayerID) in !state.bots.contains(id) }
        if let person = waiting.first(where: isPerson) { return person }
        if let batter, isPerson(batter) { return batter }
        return waiting.first ?? batter
    }

    // MARK: Host

    /// The play is live: base running is on and it hasn't been put on the board.
    static func isLive(_ state: State) -> Bool {
        state.runOn && state.phase == .play && state.run.map { $0.done == nil } == true
    }

    /// A ball a fielder can get to has been hit: the runners break (or, on a fly, wait on their bags).
    static func openRun(_ state: inout State, chance: FieldChance) {
        guard state.runOn else { return }
        state.run = contactRun(bases: state.bases, outs: state.outs, hold: chance.hang > 0 ? chance.time : nil,
                               by: chooseRunBy(state))
        state.run?.ballFielder = chance.fielder
        let auto = autoRuns(state)
        state.run?.autoOn = auto ? true : nil
        state.runDone = false
    }

    /// Auto base running, on by default: a person's runners decide for themselves with a computer runner's
    /// judgement (`autoRun`) until a Run or a Back steers one (`RunPlay.steered`). A computer sends its own calls.
    public static let autoBaseRunning = true

    /// Whether this play's runners run themselves (`autoBaseRunning`, for a person running them).
    static func autoRuns(_ state: State) -> Bool {
        guard state.autoRunOn, let by = chooseRunBy(state) else { return false }
        return !state.bots.contains(by)
    }

    /// A ball nobody can catch has been hit (not out of the park): it is live, not on the board, until the
    /// runners are done with it. Returns false when base running is off (it goes on the board as ever).
    static func openRun(_ state: inout State, hit: HitRecord) -> Bool {
        guard state.runOn, hit.kind != .homeRun else { return false }
        var ball = hit
        ball.counted = nil
        state.call = .inPlay
        state.hit = ball
        state.atBatOver = true
        beginPhase(&state, .play, seconds: liveLongest)
        state.run = contactRun(bases: state.bases, outs: state.outs, hold: nil, by: chooseRunBy(state))
        state.run?.ballFielder = hit.fielder
        let auto = autoRuns(state)
        state.run?.autoOn = auto ? true : nil
        state.runDone = false
        return true
    }

    static func clearRun(_ state: inout State) {
        state.run = nil
        state.runDone = false
        state.runCatcher = nil
    }

    /// A call must come from the player running the runners, for the live play, at a moment that is possible
    /// (the same rules as a catch tap), naming a runner.
    static func validateRun(_ state: State, _ call: RunCall, from player: PlayerID) throws -> RunPlay {
        guard state.runOn else { throw GameError("There's no base running in this game") }
        guard state.phase == .play, let run = state.run, call.pitch == state.pitchNumber else {
            throw GameError("That play is already over")
        }
        guard let by = run.by, by == player else { throw GameError("You're not running the runners") }
        let elapsed = phaseElapsed(state)
        guard call.time.isFinite, call.time >= 0, call.time <= elapsed + timingTolerance else {
            throw GameError("That run didn't line up with the play")
        }
        guard elapsed - call.time <= maxSwingLag else { throw GameError("That run arrived too late") }
        guard (1...RunCall.all).contains(call.runners), (1...maxChaseSeq).contains(call.seq),
              call.to.map({ (1...4).contains($0) }) ?? true else {
            throw GameError("That run didn't make sense")
        }
        return run
    }

    /// Makes a valid call on the live play, in order (an older `seq` is dropped), as it lands: from the phone's
    /// moment for it, no further back than `runCallReach` (nor before anything already decided on the play).
    /// A call after the play is over, or one that changes nothing, is dropped, not refused: it left the phone in
    /// good faith.
    static func applyRun(_ state: inout State, _ call: RunCall, run: RunPlay) -> [GameEffect] {
        var run = run
        if let seen = run.seen, call.seq <= seen { return [] }
        run.seen = call.seq
        state.run = run
        guard run.done == nil, (run.calls ?? 0) < runCallCap else { return [] }
        let now = phaseElapsed(state)
        let decided = run.events?.map(\.at).max() ?? 0
        let at = round(min(now, max(call.time, now - runCallReach, decided, run.caughtAt ?? 0)), 3)
        // A Run or a Back takes that runner off auto for the rest of the play (even one that changes nothing now:
        // a Back for a runner on their bag says "stay").
        if run.autoOn == true {
            let mine = run.runners.reduce(0) { $0 | ($1.inPlay && call.has($1.start) ? 1 << $1.start : 0) }
            if mine & ~(run.steered ?? 0) != 0 {
                run.steered = (run.steered ?? 0) | mine
                state.run = run
            }
        }
        let moved = applyCall(&run, call, at: at)
        guard !moved.isEmpty else { return [] }
        run.calls = (run.calls ?? 0) + 1
        run.calmSince = nil
        state.run = run
        refreshThrowChoice(&state)
        return []
    }

    /// The throw being picked offers every base where a throw would have got someone since it opened
    /// (`liveThrowTargets`; a base only ever joins, so the pad's buttons and the camera's framing never flicker as
    /// a runner stops), and its star (and the throw if nobody picks) is the best of them now.
    static func refreshThrowChoice(_ state: inout State) {
        let now = phaseElapsed(state)
        if var run = state.run, var choice = run.relayPick, let hit = state.hit, let plan = throwTimeline(hit) {
            // The throw on from a bag (`openRelayPick`), from the runners as the fielder sees them.
            let seen = fielderView(run, at: now)
            let from = basePosition(plan.base)
            let leaves = max(now, plan.caught + personTurn + (plan.miss == nil ? 0 : wideRecover))
            let targets = liveThrowTargets(seen, from: from, leaves: leaves).filter { $0 != plan.base }
            choice.targets = Array(Set(choice.targets).union(targets)).sorted()
            choice.auto = bestLiveThrow(seen, from: from, leaves: leaves).flatMap { $0 == plan.base ? nil : $0 }
                ?? choice.targets.first ?? plan.base
            if choice != run.relayPick {
                run.relayPick = choice
                state.run = run
            }
            return
        }
        guard var choice = state.throwChoice, let real = state.run, let chance = state.chance else { return }
        // Lit and starred from what the fielder can see (`fielderView`): a Run the runner hasn't acted on is not.
        let run = fielderView(real, at: now)
        let leaves = max(now, liveRelease(chance))
        let targets = liveThrowTargets(run, from: chance.point, leaves: leaves)   // thrown (the camera frames these)
        choice.targets = Array(Set(choice.targets).union(targets)).sorted()
        choice.auto = bestLiveThrow(run, from: chance.point, leaves: leaves, fielder: chance.fielder)
            ?? contestedThrow(run, from: chance.point, leaves: leaves, fielder: chance.fielder)
            ?? throwInBase(run, at: leaves, from: chance.point)
        if choice != state.throwChoice { state.throwChoice = choice }
    }

    /// When a live play's pick opens for the fielder with the ball at `chance`: as `throwOpens` has it (the camera
    /// has the bases in the picture by then). A person's tap then throws on the tap (`tapRelease`).
    public static func liveOpens(_ chance: FieldChance, caughtAt elapsed: Double) -> Double {
        throwOpens(chance, caughtAt: elapsed)
    }

    /// Whether anyone on a live play can still be put out at `t`: someone running, forced, or off their bag after a
    /// catch (`liveTargets`). With nobody, no throw is made for anyone (a fly caught with the bases empty, a batter
    /// already standing on first) and the throw pad stays down (`RunPlay.anyoneToGet`).
    static func anyoneToGet(_ run: RunPlay, at t: Double) -> Bool { !liveTargets(run, at: t).isEmpty }

    /// The base the ball is on while a person picks the throw on from it (`openRelayPick`), nil otherwise: for the
    /// throw pad (that bag takes no throw) and the camera (frame the bag and the targets).
    public static func relayPickBase(_ view: PublicView) -> Int? {
        guard view.phase == .play, let run = view.run, run.done == nil, run.relayPick != nil, view.chance == nil,
              let hit = view.hit, hit.relayTo == 0 || hit.relayTo == nil, let base = hit.throwTo else { return nil }
        return base
    }

    /// The pick open on a live play now: the first throw's (`throwChoice`), or the throw on from a bag
    /// (`RunPlay.relayPick`). What the throw pad and the play line follow.
    public static func openPick(_ view: PublicView) -> ThrowChoice? {
        if let choice = view.throwChoice { return choice }
        guard relayPickBase(view) != nil else { return nil }
        return view.run?.relayPick
    }

    /// A live play's fielding chance is settled. Caught in the air: the batter is out, and every runner off their
    /// bag heads back to touch it. Caught or fielded, the fielder has the ball and the throw is picked
    /// (`openLiveThrow`). Not caught: a fly coming down sets the forced runners off, and the ball is loose until a
    /// fielder picks it up (`stepLive`). A catch taps the fielding side (all but the catcher, `catchHaptic`).
    static func resolveLiveCatch(_ state: inout State, fielded: Bool, by player: PlayerID?) -> [GameEffect] {
        guard let chance = state.chance, var record = fielded ? state.ifFielded : state.ifMissed,
              var run = state.run else { return [] }
        let now = phaseElapsed(state)
        let moment = min(chance.time, now)
        if chance.hang > 0 {
            if fielded {
                catchFly(&run, at: moment)
            } else {
                run.dropped = true
                for i in run.runners.indices where run.runners[i].inPlay && run.runners[i].start > 0 {
                    // Down: a runner the batter pushes along has to go now.
                    run.runners[i] = run.runners[i].rebased(at: max(moment, run.runners[i].at))
                    if let forced = forcedTo(run, i), run.runners[i].goal < forced {
                        run.runners[i].target = forced
                        run.runners[i].then = nil
                        run.runners[i].pace = nil
                    }
                }
            }
        }
        run.calmSince = nil
        state.run = run
        state.phaseSteps = max(state.phaseSteps, Int((liveLongest * stepRate).rounded()))
        if fielded {
            state.runCatcher = player
            state.ifMissed = nil
            let tap = catchHaptic(state, by: player)
            openLiveThrow(&state, chance: chance, thrower: player ?? chance.by ?? state.pitcher,
                          lag: player == nil ? 0.5 : max(0, now - chance.time))
            return tap + (stepLive(&state) ?? [])
        }
        record.chance = chance
        record.fielded = false
        record.route = state.route.isEmpty ? nil : state.route
        record.counted = nil
        // A person fields this side: they pick it up in a beat (`fumbleRecover`).
        let fielding = state.teams.indices.contains(1 - state.half) ? state.teams[1 - state.half] : []
        record.quickPickup = fielding.contains { !state.bots.contains($0) && !state.left.contains($0) } ? true : nil
        // Someone else goes for the loose ball, from the miss: if they were covering a bag, it is taken over
        // (`LiveCovers.cover`).
        if record.fielder != chance.fielder, var run = state.run {
            run.pickupFielder = record.fielder
            run.pickupFrom = round(chance.time, 3)
            state.run = run
        }
        state.chance = nil
        state.ifFielded = nil
        state.ifMissed = nil
        state.route = []
        state.hit = record
        state.call = .inPlay
        state.atBatOver = true
        return []
    }

    /// A fly is caught at `moment`: the batter is out, and every runner off their bag then heads back to touch it
    /// (they can be doubled off until they do). A runner standing on it (or only leading off) can go at once.
    public static func catchFly(_ run: inout RunPlay, at moment: Double) {
        run.caughtAt = round(moment, 3)
        for i in run.runners.indices where run.runners[i].inPlay {
            var r = run.runners[i].rebased(at: max(moment, run.runners[i].at))
            if r.start == 0 {
                r.out = r.at
            } else if !(r.target == r.start && abs(r.s - Double(r.start)) <= leadOff(base: r.start) + 0.01) {
                r.retouch = true
                r.target = r.start
                r.then = nil
                r.pace = nil
            }
            run.runners[i] = r
        }
    }

    /// The fielder has the ball (`chance`: where and when): the throw is picked by `thrower`, the bases it could
    /// get someone at lit (`liveTargets`; none when nobody is running, and the pad stays down until someone is).
    static func openLiveThrow(_ state: inout State, chance: FieldChance, thrower: PlayerID?, lag: Double) {
        state.chance = chance
        guard let thrower else { return }
        let opens = liveOpens(chance, caughtAt: phaseElapsed(state))
        state.throwChoice = ThrowChoice(targets: [], auto: 1, opens: opens, window: liveThrowWindow,
                                        thrower: thrower, lag: lag)
        refreshThrowChoice(&state)
    }

    /// A live play's throw: the ball leaves the hand at the pick (never before the fielder could have it away, nor
    /// further back than `runCallReach`) and flies to `base`; the call is made as it gets there (`stepLive`).
    /// `strength`: the throw meter's verdict (strong without the meter): a slow throw leaves `slowThrowSeconds`
    /// later, a wide one gets nobody.
    static func resolveLiveThrow(_ state: inout State, to base: Int, at time: Double,
                                 strength: ThrowStrength = .strong, tapped: Bool = false) -> [GameEffect] {
        guard let chance = state.chance, var choice = state.throwChoice, let record = state.ifFielded,
              var run = state.run, (1...4).contains(base) else { return [] }
        let now = phaseElapsed(state)
        // From the fielder's own release (the old race's clock: a quick pick costs nothing), never further back
        // than `runCallReach`. A person's tap throws on the tap (`tapRelease`): the throw is made from the tap,
        // after the glove-to-hand (`throwRelease`), not queued behind an outfielder's crow hop or the grip on a
        // loose ball (it left up to half a second after the tap, John's playtest); up from a dive first, as ever.
        let floor = tapped && !(chance.dive || chance.layout != nil)
            ? max(time + tapRelease, chance.time + throwRelease) : max(time, liveRelease(chance))
        let picked = round(max(floor, now - runCallReach), 2)
        // How it came off the hand (`ThrowGrade`): a computer's rolled by its level; a person's is a good throw,
        // tapped or made for them (John, Nov 24: no skill check on the throw; deciding quickly is the skill, since
        // the ball leaves on the tap); the hold meter's verdict when that is on.
        let grade: ThrowGrade
        switch strength {
        case .wide: grade = .wild
        case .slow: grade = .poor
        case .strong:
            let roll = unitHash(UInt64(max(state.pitchNumber, 0)) &+ 0x7A9, 1)
            if state.bots.contains(choice.thrower) {
                grade = computerThrowGrade(difficulty: state.difficulty, roll: roll,
                                           computerLevel: computerLevel(state, choice.thrower))
            } else {
                grade = .good
            }
        }
        let late = strength != .strong ? slowThrowSeconds : grade == .poor ? poorThrowLate : 0
        // The ball leaves now, never held for the cover (`LiveCovers`): to a cover not on the bag yet it is lobbed
        // a little softer to get there as they do, and a cover later still takes it on the way and carries it on
        // (`liveThrowArc`); the call is made once they are on the bag with it, never before.
        let cover = run.covers.map { $0.onBag(base) }
        // The base joins the choice's (so the throw's shot frames it), except a throw in with no out anywhere: the
        // camera keeps the shot it eased out to.
        if !choice.targets.contains(base), !choice.targets.isEmpty {
            choice.targets = (choice.targets + [base]).sorted()
        }
        var hit = record
        hit.chance = chance
        hit.fielded = chance.window > 0 ? true : record.fielded
        hit.choice = choice
        hit.throwTo = base
        var leaves = ((picked + late) * 100).rounded(.up) / 100
        // Run onto the bag (no throw): never slowed by the throw's grade.
        let runsIt = ((picked + (strength == .strong ? 0 : late)) * 100).rounded(.up) / 100
        hit.throwAt = leaves
        let arc = liveThrowArc(from: chance.point, to: base, leaves: leaves, coverOn: cover.flatMap { $0 },
                               carry: throwCarry(from: chance.point, pitch: state.pitchNumber, throwIndex: 1)
                                   * (grade == .great ? greatThrowCarry : 1))
        if let carry = liveCarry(run, from: chance.point, leaves: runsIt, to: base, fielder: chance.fielder),
           carry <= (cover.flatMap { $0 }.map { _ in arc.held } ?? .infinity) + 1e-9 {
            // Nearer the bag than its cover: the fielder runs it there themselves (no throw, so never wide).
            leaves = runsIt
            hit.throwAt = leaves
            hit.carried = true
            hit.throwFlight = ((carry - leaves) * 1000).rounded(.up) / 1000
            hit.throwHeld = nil
            hit.wide = nil
            hit.slow = nil
        } else {
            hit.carried = nil
            hit.throwFlight = (arc.flight * 1000).rounded() / 1000
            let lands = leaves + hit.throwFlight!
            hit.throwHeld = arc.held > lands + 1e-6 ? (arc.held * 1000).rounded(.up) / 1000 : nil
            // A bag nobody covers: the throw gets nobody, and drops beside it (as a wide one).
            let open = cover.map { $0 == nil } ?? false
            hit.wide = grade == .wild || open ? true : nil
            hit.slow = grade == .poor ? true : nil
            hit.throwGrade = grade == .good ? nil : grade
        }
        hit.relayTo = 0
        hit.relayAt = nil
        hit.counted = nil
        if !state.route.isEmpty { hit.route = state.route }
        state.hit = hit
        state.chance = nil
        state.throwChoice = nil
        state.ifFielded = nil
        state.ifMissed = nil
        state.route = []
        run.throwsMade = 1
        run.judged = 0
        run.calmSince = nil
        // Where the batter was going as the throw was made (a base past it they took on the throw).
        if let i = run.index(0), run.runners[i].inPlay { run.batterBase = run.runners[i].advanced(to: now).goal }
        state.run = run
        return stepLive(&state) ?? []
    }

    /// Every step of a live play: the runners run, touching bases (`LiveRunner.touch`: safe ahead of a throw,
    /// tagged running into a base where the ball is held); throws are judged as they get to their bases
    /// (`judgeArrival`); a loose ball's fielder picks it up and the throw is picked; a fielder with the ball
    /// throws on when that gets someone (the host's own throw after the pick's time is up, and the one throw on
    /// from the base); and once nobody is between bases with the ball held for the beat, or on the third out, the
    /// play goes on the board (`settleLive`). Nil when the play isn't live.
    static func stepLive(_ state: inout State) -> [GameEffect]? {
        guard isLive(state), var run = state.run else { return nil }
        let now = phaseElapsed(state)
        let effects: [GameEffect] = []
        // Touches and arrivals, in order (a throw is judged once a tie's worth of time has gone by after it).
        for _ in 0..<64 {
            var next: (t: Double, runner: Int?, base: Int)?
            for (i, r) in run.runners.enumerated() {
                guard let touch = r.nextTouch(), touch.at <= now + 1e-9 else { continue }
                if next.map({ touch.at < $0.t }) ?? true { next = (touch.at, i, touch.base) }
            }
            if let arrival = pendingArrival(state, run), arrival.t + runnerTie <= now + 1e-9,
               next.map({ arrival.t + runnerTie < $0.t }) ?? true {
                next = (arrival.t + runnerTie, nil, arrival.base)
            }
            guard let event = next else { break }
            if let i = event.runner {
                touch(&run, i, base: event.base, at: event.t, hit: state.hit)
            } else {
                judgeArrival(&run, base: event.base, at: event.t - runnerTie, hit: state.hit)
            }
        }
        // Close calls whose beat is up are made now (`RunPlay.calling`), and a rundown plays on (`stepRundown`).
        makeDueCalls(&run, at: now)
        state.run = run
        stepRundown(&state)
        if let after = state.run { run = after }
        let staging = !(run.calling ?? []).isEmpty || run.liveRundown != nil
        // The third out waits for its own call (and any other being staged) before the play goes on the board.
        if state.outs + run.outsMade >= outsPerHalf { return staging ? effects : effects + settleLive(&state) }
        // A loose ball: the fielder picks it up, and the throw is picked.
        if state.chance == nil, let hit = state.hit, hit.throwTo == nil, now >= livePickup(hit) {
            var spot = FieldChance(fielder: hit.fielder, x: hit.fieldX, y: hit.fieldY, time: livePickup(hit), window: 0,
                                   hang: 0, dive: false, by: state.fieldBy, flight: hit.flightLaunch)
            spot.difficulty = state.difficulty
            state.ifFielded = hit
            state.hit = nil
            openLiveThrow(&state, chance: spot, thrower: state.fieldBy ?? state.pitcher, lag: 0.5)
            // The ball is in the fielder's hand at once, but the pick waits for the camera to have the bases.
            if var choice = state.throwChoice, choice.opens < loosePickOpens(hit) {
                choice.opens = round(loosePickOpens(hit), 3)
                state.throwChoice = choice
            }
        } else {
            refreshThrowChoice(&state)
        }
        // The player's runners on auto decide for themselves (`autoRun`).
        autoRun(&state)
        if let after = state.run { run = after }
        // Every throw the host makes for a fielder is chosen from what that fielder can see (`fielderView`).
        let seen = fielderView(run, at: now)
        if let choice = state.throwChoice, let chance = state.chance {
            let leaves = max(now, liveRelease(chance))
            let best = bestLiveThrow(seen, from: chance.point, leaves: leaves, fielder: chance.fielder)
            // Nobody to get yet, and the beat to pick has gone by (`throwInWait`) with a runner still on the way: in,
            // to where the lead runner is going (`throwInBase`). With nobody on the way at all no throw is made for
            // anyone (a fly caught with the bases empty, a batter standing on first): the ball stays in the hand
            // and the play ends on the beat; if a runner breaks after the pick's time, the fielder throws then.
            let nothingOn = choice.targets.isEmpty && now >= max(choice.opens, liveRelease(chance)) + throwInWait
            let throwIn = anyoneToGet(seen, at: now) && throwInUseful(from: chance.point)
            if now >= choice.closes + choice.wait || nothingOn,
               let base = best ?? contestedThrow(seen, from: chance.point, leaves: leaves, fielder: chance.fielder)
                ?? (throwIn ? throwInBase(seen, at: leaves, from: chance.point) : nil) {
                return effects + resolveLiveThrow(&state, to: base, at: now)
            }
            // Never a sure out let go: with the ball in hand and no pick yet, the fielder throws on their own at the
            // last moment a throw still gets someone.
            if state.throwChoice != nil, now >= choice.opens + pickupSeconds, let base = best,
               bestLiveThrow(seen, from: chance.point, leaves: leaves + lastChance, fielder: chance.fielder) == nil {
                return effects + resolveLiveThrow(&state, to: base, at: now)
            }
        }
        // The throw on from the bag the last throw went to: a person's own pick (`openRelayPick`, the first throw on),
        // or the fielder's own when it gets someone or makes a close play of it (`contestedThrow`): the play goes on
        // while someone can be put out, throw after throw (`liveThrows`), not just once.
        if let hit = state.hit, let plan = throwTimeline(hit), let last = plan.legs.last, !run.ballIn,
           (run.judged ?? 0) >= plan.legs.count, state.chance == nil, run.liveRundown == nil {
            let extra = last.miss == nil ? 0 : wideRecover
            let from = basePosition(last.base)
            if let choice = run.relayPick {
                // A person's pick: their time is up, or a sure out is about to slip away.
                let leaves = max(now, last.caught + personTurn + extra)
                func bestOn(_ t: Double) -> Int? {
                    bestLiveThrow(seen, from: from, leaves: t).flatMap { $0 == last.base ? nil : $0 }
                }
                let best = bestOn(leaves)
                if now >= choice.closes + choice.wait {
                    state.run?.relayPick = nil
                    if let best { makeRelay(&state, to: best, leaves: leaves) }
                } else if let best, now >= choice.opens + pickupSeconds, bestOn(leaves + lastChance) == nil {
                    state.run?.relayPick = nil
                    makeRelay(&state, to: best, leaves: leaves)
                }
            } else if !openRelayPick(&state, plan: plan) {
                // The fielder on the bag: a quick throw at a runner going on (`quickTurn`), the full pivot for a
                // double play's force (`relayTurn`).
                let full = relayTurn(realFlight: hit.chance?.flight != nil) + extra
                if now >= last.caught + quickTurn + extra,
                   let base = bestLiveThrow(seen, from: from, leaves: now)
                    ?? contestedThrow(seen, from: from, leaves: now), base != last.base,
                   now >= last.caught + full || !forcedAt(run, base: base) {
                    makeRelay(&state, to: base, leaves: now)
                }
            }
            if let after = state.run { run = after }
        }
        // The end: nobody between bases and the ball held, for the beat (shorter with nobody left: `quietEndBeat`).
        let moving = run.runners.contains { $0.inPlay && ($0.running(at: now) || $0.retouch == true) }
            || !(run.calling ?? []).isEmpty || run.liveRundown != nil
        let loose = (state.chance != nil && state.throwChoice == nil)
            || (state.chance == nil && state.hit.map { $0.throwTo == nil } == true)
            || pendingArrival(state, run) != nil
        if moving || loose {
            if run.calmSince != nil {
                run.calmSince = nil
                state.run = run
            }
            return effects
        }
        let since = run.calmSince ?? now
        if run.calmSince == nil {
            run.calmSince = round(now, 3)
            state.run = run
        }
        var beat = run.caughtAt.map { now - $0 < tagUpBeat + 0.5 } == true ? tagUpBeat : liveEndBeat
        // Nothing more can happen (nobody left on the bases, or the ball is in): only the beat for the catch to read.
        // (Everyone standing still: not even stepping back onto a bag.)
        // So too an infielder keeping the ball with everyone standing on a bag (`throwInUseful`): nobody is going
        // anywhere against a ball in the infield (it ran about three seconds past "Safe" in John's playtest).
        let held = state.chance.map { !throwInUseful(from: $0.point) } == true && state.throwChoice != nil
            && run.caughtAt == nil && !anyoneToGet(run, at: now)
        if !run.runners.contains(where: \.inPlay)
            || (run.ballIn || held) && !run.runners.contains(where: { $0.inPlay && $0.moving(at: now) }) {
            beat = min(beat, quietEndBeat)
        }
        if now - since >= beat - 1e-9 { return effects + settleLive(&state) }
        return effects
    }

    /// Whether a ball at `base` would be a force there (someone forced to it now): the double play's turn.
    static func forcedAt(_ run: RunPlay, base: Int) -> Bool {
        run.runners.indices.contains { forcedTo(run, $0) == base }
    }

    /// The throw on from the bag the first throw went to (`state.hit`), leaving at `leaves` for `base`, to meet the
    /// fielder covering it as the first throw does (`liveThrowArc`). The ball is in after it (`liveThrows`).
    static func makeRelay(_ state: inout State, to base: Int, leaves at: Double) {
        guard var relayed = state.hit, let plan = throwTimeline(relayed), let last = plan.legs.last,
              var run = state.run, base != last.base, (1...4).contains(base) else { return }
        let throwIndex = plan.legs.count + 1
        var leaves = (at * 100).rounded(.up) / 100
        let from = basePosition(last.base)
        if plan.relayStart == nil {
            relayed.relayTo = base
            relayed.relayAt = leaves
            let arc = liveThrowArc(from: from, to: base, leaves: leaves, coverOn: run.covers?.onBag(base),
                                   carry: throwCarry(from: from, pitch: state.pitchNumber, throwIndex: throwIndex))
            relayed.relayFlight = (arc.flight * 1000).rounded() / 1000
            let lands = leaves + relayed.relayFlight!
            relayed.relayHeld = arc.held > lands + 1e-6 ? (arc.held * 1000).rounded(.up) / 1000 : nil
        } else {
            // A throw after the throw on: a computer's rolled like its first (`computerThrowGrade`: now and then
            // slow, or wild and loose, and the runners go on), the host's own for a person an ordinary one.
            var grade = ThrowGrade.good
            if let thrower = relayed.choice?.thrower, state.bots.contains(thrower) {
                let roll = unitHash(UInt64(max(state.pitchNumber, 0)) &+ 0x7A9, UInt64(throwIndex))
                grade = computerThrowGrade(difficulty: state.difficulty, roll: roll,
                                           computerLevel: computerLevel(state, thrower))
            }
            if grade == .poor { leaves = ((leaves + poorThrowLate) * 100).rounded(.up) / 100 }
            let cover = run.covers.map { $0.onBag(base) }
            let arc = liveThrowArc(from: from, to: base, leaves: leaves, coverOn: cover.flatMap { $0 },
                                   carry: throwCarry(from: from, pitch: state.pitchNumber, throwIndex: throwIndex)
                                       * (grade == .great ? greatThrowCarry : 1))
            let flight = (arc.flight * 1000).rounded() / 1000
            let open = cover.map { $0 == nil } ?? false
            let wide = grade == .wild || open
            relayed.onward = (relayed.onward ?? []) + [OnwardThrow(
                to: base, at: leaves, flight: flight,
                held: !wide && arc.held > leaves + flight + 1e-6 ? (arc.held * 1000).rounded(.up) / 1000 : nil,
                wide: wide ? true : nil)]
        }
        if var choice = relayed.choice, !choice.targets.contains(base) {
            choice.targets = (choice.targets + [base]).sorted()
            relayed.choice = choice
        }
        state.hit = relayed
        run.throwsMade = throwIndex
        run.calmSince = nil
        run.relayPick = nil
        state.run = run
    }

    /// A person's throw caught on a bag: the pick opens again for the fielder there, on the same person's phone
    /// (the throw pad comes back, `ThrowChoice` with the bag the ball is on idle, `relayPickBase`), while someone can
    /// still be put out. The throw leaves on their tap, no sooner than `personTurn` after the catch on the bag; if
    /// they don't pick, the fielder throws for them when a sure out is about to slip away, or at the pick's end.
    /// Once a play. False when it isn't theirs (a computer's throw, or nobody to get): the fielder's own throw on.
    @discardableResult
    static func openRelayPick(_ state: inout State, plan: ThrowTimeline) -> Bool {
        guard var run = state.run, let hit = state.hit, let thrower = hit.choice?.thrower,
              !state.bots.contains(thrower), state.players.contains(thrower), !state.left.contains(thrower) else {
            return false
        }
        // Once a play, for the throw on from the first throw's bag; any throw after it is the fielder's own.
        if run.relayOffered != nil || plan.relayStart != nil { return false }
        let now = phaseElapsed(state)
        guard anyoneToGet(run, at: now) else { return false }
        run.relayOffered = round(now, 3)
        run.relayPick = ThrowChoice(targets: [], auto: plan.base, opens: max(now, plan.caught), window: relayWindow,
                                    thrower: thrower, lag: hit.choice?.lag ?? 0.3)
        state.run = run
        refreshThrowChoice(&state)
        return true
    }

    /// A person's pick of the throw on (`openRelayPick`): to `base`, leaving on the tap (`time`, no further back
    /// than `runCallReach`), never before `personTurn` after the catch on the bag. A tap on the bag the ball is on
    /// keeps it there.
    static func resolveLiveRelay(_ state: inout State, to base: Int, at time: Double) -> [GameEffect] {
        guard let hit = state.hit, let plan = throwTimeline(hit), state.run?.relayPick != nil else { return [] }
        state.run?.relayPick = nil
        guard base != plan.base else { return [] }
        let now = phaseElapsed(state)
        let extra = plan.miss == nil ? 0 : wideRecover
        makeRelay(&state, to: base, leaves: max(time, now - runCallReach, plan.caught + personTurn + extra))
        return stepLive(&state) ?? []
    }

    // MARK: Auto base running

    /// How often the host looks at runners on auto (seconds), and when it first does after contact.
    static let autoLook = 0.2
    /// The time to spare a runner on auto wants before going on, and how far short they must be judged before
    /// coming back (a computer runner's middle judgement, `BaseballBot.runDaring`, with no misjudging). It was
    /// 0.25: runners only went with time to burn, so plays at the bag were all lopsided (3 in 100 close in
    /// computer games, `BaseballPlaysBotTests`; about 7 in 100 with runners this bold, runs a game about as before).
    public static let autoDaring = 0.1
    public static let autoBackMargin = 0.4

    /// Auto base running (`RunPlay.autoOn`): every `autoLook`, each of the player's runners not steered this play
    /// (`RunPlay.onAuto`) goes on when they would make the next base with `autoDaring` to spare against the ball
    /// (`liveBall`, `liveRunMargin`), and comes back when a runner on the way is sure to be beaten there, the
    /// same judgement a computer runner makes (`BaseballBot.runCall`), without its misjudging. Lead runner first.
    /// On a fly they wait for the catch and then tag up the same way. Host only; made as calls are (`applyCall`).
    static func autoRun(_ state: inout State) {
        guard var run = state.run, run.autoOn == true, run.done == nil, (run.calls ?? 0) < runCallCap - 1 else { return }
        let now = phaseElapsed(state)
        let step = Int((now / autoLook).rounded(.down))
        guard now >= autoLook * 2, abs(now - Double(step) * autoLook) < dt / 2 + 1e-9 else { return }
        guard let ball = liveBall(chance: state.chance, choice: state.throwChoice, hit: state.hit, run: run, at: now)
        else { return }
        var changed = false
        for leg in run.runners(at: now).reversed() where leg.inPlay && run.onAuto(leg.start) {
            let start = leg.start
            let ahead = leg.running(at: now) ? leg.goal + 1 : Int(floor(leg.spot(at: now) + 1e-6)) + 1
            if ahead <= 4, let margin = liveRunMargin(run, ball: ball, runner: start, to: ahead, at: now),
               margin > autoDaring {
                let call = RunCall(pitch: state.pitchNumber, seq: Int.max, runner: start, go: true, time: now)
                if !applyCall(&run, call, at: now).isEmpty { changed = true }
                continue
            }
            if leg.running(at: now), Double(leg.goal) > leg.spot(at: now),
               let margin = liveRunMargin(run, ball: ball, runner: start, to: leg.goal, at: now),
               margin < -autoDaring - autoBackMargin {
                let call = RunCall(pitch: state.pitchNumber, seq: Int.max, runner: start, go: false, time: now)
                if !applyCall(&run, call, at: now).isEmpty { changed = true }
            }
        }
        guard changed else { return }
        run.calls = (run.calls ?? 0) + 1
        run.calmSince = nil
        state.run = run
        refreshThrowChoice(&state)
    }

    /// The next throw leg still to be judged: its base and when it gets there.
    static func pendingArrival(_ state: State, _ run: RunPlay) -> (t: Double, base: Int)? {
        guard let hit = state.hit, let plan = throwTimeline(hit) else { return nil }
        let legs = plan.legs, judged = run.judged ?? 0
        guard legs.indices.contains(judged) else { return nil }
        return (legs[judged].caught, legs[judged].base)
    }

    /// Runner `i` touches `base` at `t`: running into a base where the ball is held, they are tagged out (not a
    /// runner only stepping back onto the bag they led off); reaching it with a throw on its way there, they are
    /// safe. Either within `closePlay` of the ball is a close play: the call waits a beat (`RunPlay.calling`). A
    /// runner in a rundown who gets to either of its bags is safe there, out of it.
    static func touch(_ run: inout RunPlay, _ i: Int, base: Int, at t: Double, hit: HitRecord?) {
        let before = run.runners[i]
        let forced = forcedTo(run, i) == base
        var r = before
        r.touch(base, at: t)
        if var caught = run.liveRundown, caught.start == r.start, caught.low == base || caught.high == base {
            // Out of the rundown: back on a bag (or on to the one ahead).
            caught.over = round(t, 3)
            caught.escaped = true
            run.rundown = caught
            r.jog = nil
            r.target = base
            r.then = nil
            run.runners[i] = r
            run.events = (run.events ?? []) + [RunEvent(start: r.start, base: base, out: false, at: t, tag: true)]
            return
        }
        let ledOff = before.touched == base && abs(before.s - Double(base)) <= leadOff(base: base) + 0.01
        if heldBase(hit, at: t) == base, !ledOff {
            // Ran into the tag: close when they were nearly there as it went on.
            let held = hit.flatMap(throwTimeline).flatMap { ballHeld($0, base: base) } ?? t
            if t - (held + tagSeconds) < closePlay {
                r.out = round(t + closeCallBeat, 3)
                call(&run, RunEvent(start: r.start, base: base, out: true, at: t + closeCallBeat, tag: true, made: t))
            } else {
                r.out = r.at
                run.events = (run.events ?? []) + [RunEvent(start: r.start, base: base, out: true, at: t, tag: true)]
            }
        } else if throwInFlight(hit, at: t) == base, r.target == base, r.then == nil {
            // Safe only for a runner who stops there: one rounding it for a further base isn't called yet (they
            // may still be put out going on, or come back: `judgeArrival` calls them safe once the ball is there).
            let plan = hit.flatMap(throwTimeline)
            let held = plan.flatMap { ballHeld($0, base: base) }
            let due = held.map { $0 + (forced ? 0 : tagSeconds) }
            if let held, let due, due - t < closePlay {
                // In just ahead of it: the slide, the ball (and the tag) a moment later, then the call.
                let made = max(t, held)
                call(&run, RunEvent(start: r.start, base: base, out: false, at: made + closeCallBeat, tag: !forced,
                                    made: made))
            } else {
                run.events = (run.events ?? []) + [RunEvent(start: r.start, base: base, out: false, at: t,
                                                            tag: !forced)]
            }
        }
        run.runners[i] = r
    }

    /// A throw gets to `base` at `t`: the call (`outsAt`), made now. A wide throw gets nobody. A runner beaten
    /// there by less than `closePlay` is a close play (staged, called a beat later); a runner the tag would have
    /// to chase down well short of the bag (`rundownGap`) is caught in a rundown instead (`startRundown`).
    static func judgeArrival(_ run: inout RunPlay, base: Int, at t: Double, hit: HitRecord?) {
        run.judged = (run.judged ?? 0) + 1
        guard let plan = hit.flatMap(throwTimeline), let judging = plan.legs.dropFirst((run.judged ?? 1) - 1).first,
              judging.miss == nil else { return }
        // They stop where they are as the call is made (a tie's worth after the ball got there), never pulled back.
        let called = t + runnerTie
        let outs = outsAt(run, base: base, at: t)
        for i in outs {
            var r = run.runners[i]
            let forced = forcedTo(run, i) == base
            let reach = reachTime(r, base: base)
            let due = t + (forced ? 0 : tagSeconds)
            // (Only with a fielder on the other bag to throw to: otherwise it is the tag as ever.) A runner going
            // back to a bag the ball beats them to is caught the same way, between it and the bag ahead.
            let p = r.spot(at: max(t, r.at))
            let back = p > Double(base) + 1e-6
            let other = back ? base + 1 : base - 1
            if !forced, r.retouch != true, run.rundown == nil, (1...4).contains(base), (1...4).contains(other),
               abs(Double(base) - p) > rundownGap,
               run.covers.map({ ($0.onBag(other) ?? .infinity) <= called }) ?? true {
                // Near enough the other bag to beat a throw there: they just go to it (no out, no rundown).
                // (Caught going back, they would jog the rest of the way to the bag ahead in a rundown,
                // `rundownStride`: judged at that pace, so a rundown never starts with them all but there.)
                let away = abs(p - Double(other)) / (runnerSpeed * (back ? rundownStride : 1))
                let throwThere = (basePosition(base % 4) - basePosition(other % 4)).length / throwSpeed + rundownCatch
                let free = !run.runners.contains { $0.start != r.start && $0.inPlay && $0.goal == other && other < 4 }
                if away < throwThere, free {
                    var away = r.rebased(at: max(called, r.at))
                    away.was = away.goal
                    away.turned = round(called, 3)
                    away.target = other
                    away.then = nil
                    away.pace = nil
                    run.runners[i] = away
                    continue
                }
                startRundown(&run, i, ball: base, other: other, at: called)
                continue
            }
            if reach - due < closePlay {
                // Bang-bang: the foot (sliding in) against the glove; the call a beat after.
                let made = forced ? max(reach, t) : due
                r.out = round(made + closeCallBeat, 3)
                run.runners[i] = r
                call(&run, RunEvent(start: r.start, base: base, out: true, at: made + closeCallBeat, tag: !forced,
                                    made: made))
                continue
            }
            if r.at <= called {
                r.s = round(r.spot(at: called), 4)
                r.at = round(called, 3)
            }
            r.out = r.at
            run.runners[i] = r
            run.events = (run.events ?? []) + [RunEvent(start: r.start, base: base, out: true, at: t, tag: !forced)]
        }
        // Nobody out there: a runner standing on that bag who got there on this throw (and wasn't called as they
        // did, rounding it, or back on it from rounding it) is called safe now.
        guard outs.isEmpty else { return }
        let start = judging.start
        for r in run.runners where r.inPlay && r.touched == base && r.target == base && r.at >= start - 1e-6 {
            let called = (run.events ?? []).contains { $0.start == r.start && $0.base == base }
                || (run.calling ?? []).contains { $0.start == r.start && $0.base == base }
            if !called {
                run.events = (run.events ?? []) + [RunEvent(start: r.start, base: base, out: false, at: t)]
            }
        }
    }

    /// Puts a live play on the board: where everyone stands (out, a base, or home), the outs and the runs, and
    /// what it is called (`liveKind`). It stays up `liveSettle` before the next pitch.
    static func settleLive(_ state: inout State) -> [GameEffect] {
        guard var run = state.run, run.done == nil else { return [] }
        let now = phaseElapsed(state)
        guard var record = state.hit ?? state.ifFielded else { return [] }
        // Nothing left half-called (the safety net, `liveLongest`).
        makeDueCalls(&run, at: .infinity)
        if var caught = run.liveRundown {
            caught.over = round(now, 3)
            run.rundown = caught
        }
        if let chance = state.chance {
            record.chance = chance
            record.fielded = chance.window > 0 ? true : record.fielded
            if !state.route.isEmpty { record.route = state.route }
        }
        var ends = [-1, -1, -1, -1]
        for r in run.runners(at: now) {
            ends[r.start] = r.out != nil ? 0 : min(4, r.touched >= 4 ? 4 : r.target)
        }
        settle(&record, runners: ends, bases: run.bases)
        // A base the batter took on the throw isn't part of the hit (a single, and on to second on the throw).
        var hitEnds = ends
        if let reached = run.batterBase, hitEnds[0] > reached { hitEnds[0] = max(reached, 1) }
        // A batter put out going for one more base after a hit still has the hit, to the last base they were safe
        // at (a double, then out at third: "Double", not "Ground out").
        var reached = run.runners(at: now).first { $0.start == 0 }.map { min($0.touched, 3) } ?? 0
        if let base = run.batterBase, reached > base { reached = max(base, 1) }
        record.kind = liveKind(record.kind, ends: hitEnds, caught: run.caught, batterReached: reached)
        record.relayTo = record.relayTo ?? 0
        record.counted = nil
        state.chance = nil
        state.throwChoice = nil
        state.ifFielded = nil
        state.ifMissed = nil
        state.route = []
        run.done = round(now, 3)
        run.relayPick = nil
        state.run = run
        state.runDone = true
        let outsBefore = state.outs
        let settle = state.outs + record.outs >= outsPerHalf ? sideRetiredSettle : liveSettle
        var effects = applyHit(&state, record, continuing: true, length: now + settle)
        if state.outs > outsBefore + (run.caught ? 1 : 0) {
            effects.append(.haptic(.success, players: state.teams[1 - state.half]))
        }
        return effects
    }

    /// What a live play is called, from the ball's own play (`kind`) and where everyone ended (`ends`).
    /// `batterReached`: the last base the batter was safe at (for a batter put out after their hit).
    static func liveKind(_ kind: HitKind, ends: [Int], caught: Bool, batterReached: Int = 0) -> HitKind {
        let outs = ends.filter { $0 == 0 }.count
        if caught {
            if outs >= 2 { return .doublePlay }
            switch kind {
            case .flyOut, .lineOut, .popOut: return kind
            default: return .flyOut
            }
        }
        if ends[0] == 0 {
            if outs < 2, kind.isHit, batterReached >= 1 {
                return batterReached == 1 ? .single : batterReached == 2 ? .double : .triple
            }
            return outs >= 2 ? .doublePlay : .groundOut
        }
        if outs >= 2 { return .doublePlay }
        if kind.isHit {
            switch ends[0] {
            case ...1: return .single
            case 2: return .double
            default: return .triple
            }
        }
        return outs == 1 ? .forceOut : .fieldersChoice
    }
}

// MARK: - The calls on the field

extension Baseball {
    /// A throw's call (`throwCall`): the bag, the runner and whether they were out.
    public typealias ThrowCall = (base: Int, start: Int, out: Bool)

    /// The latest Out or Safe made at a bag on the play: on a live play the last of its calls (`RunPlay.events`),
    /// made as it happened; on the old play (no base running) the runner forced where the ball went (the batter at
    /// first, the runner on third tagging home). Nil when there is none.
    public static func throwCall(_ hit: HitRecord, run: RunPlay?) -> ThrowCall? {
        if let run {
            guard let last = run.events?.last else { return nil }
            return (last.base, last.start, last.out)
        }
        guard let base = hit.throwTo, (1...4).contains(base), hit.runners.count == 4 else { return nil }
        let fate = hit.runners[base - 1]
        guard fate == 0 || fate == base else { return nil }
        return (base, base - 1, fate == 0)
    }

    /// The fielding chance a fielder had a real try at and didn't hold (a bobble, a drop, a ball off the glove),
    /// nil for any other play: what makes "Bobbled!" while the ball is loose and on the call after.
    public static func bobble(_ hit: HitRecord?) -> FieldChance? {
        guard let hit, hit.fielded == false, let chance = hit.chance, chance.window > 0, chance.foul != true,
              hit.kind != .homeRun else { return nil }
        return chance
    }

    /// What a settled play is called on the field (the title and the line under it) when the hit alone doesn't
    /// say it: a batter safe on a bobble ("Bobbled!" over "Safe at 2nd"; it used to read "Double · Through the
    /// infield"), or one who took a base on a throw ("Single" over "To 2nd on the throw"). Nil: say the play as
    /// ever.
    public static func playWords(_ hit: HitRecord, run: RunPlay?) -> (title: String, sub: String?)? {
        guard let run, run.done != nil, hit.runners.count == 4 else { return nil }
        let batter = hit.runners[0]
        guard batter > 0 else { return nil }
        let reached = batter >= 4 ? "Scores" : "Safe at \(baseName(batter))"
        if bobble(hit) != nil, !run.caught { return ("Bobbled!", reached) }
        if let base = run.batterBase, batter > max(base, 1) {
            return (hit.kind.title, batter >= 4 ? "Home on the throw" : "To \(baseName(batter)) on the throw")
        }
        return nil
    }

    /// The words for `throwCall`: "Out at second", "Safe at home".
    public static func throwCallText(_ hit: HitRecord, run: RunPlay?) -> String? {
        throwCallText(throwCall(hit, run: run))
    }

    /// The words for a call already worked out (`BaseballClient.throwCall(for:run:)`).
    public static func throwCallText(_ call: ThrowCall?) -> String? {
        guard let call else { return nil }
        return "\(call.out ? "Out" : "Safe") at \(baseName(call.base))"
    }
}

// MARK: - Drawing the runners

extension Baseball {
    /// Where every runner is at play-clock `time` on a phone, or nil when the old drawing applies (no running
    /// play). From the live play's runners (`LiveRunner.spot(at:)`), with `extra` (this phone's own calls the host
    /// hasn't shown back yet) made on them; a runner is out from the moment the host put them out.
    public static func runnerSpots(_ view: PublicView, extra: [RunCall] = [], at time: Double) -> [RunnerSpot]? {
        guard view.phase == .play, let run = view.run, !run.runners.isEmpty else { return nil }
        let after = predicted(run, extra: extra)
        let waiting = after.flyUp
        return after.runners.map { leg in
            let r = leg.advanced(to: time)
            let out = r.out.map { time >= $0 - 1e-9 } ?? false
            let s = r.spot(at: time)
            var spot = RunnerSpot(start: r.start, s: s, target: r.goal, touched: r.touched, out: out)
            if out, let at = r.out { spot.outFor = max(0, time - at) }
            spot.retouch = r.retouch == true
            spot.holding = waiting && r.start > 0 && r.target == r.start && abs(s - Double(r.start)) < 0.3
            return spot
        }
    }
}
