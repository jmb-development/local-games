import Foundation
import GameCore
import RealtimeKit

/// Computer player for Spoon Ball. It sees only the public view, like a phone.
///
/// - **Pitching:** after a short think it picks a pitch (weaker bots mostly throw Simmers down the middle; stronger
///   ones mix pitches, keep the ball low where it is hard to lift, and waste one just off the plate when ahead in
///   the count) and lets go of the wind-up gauge near the pitch's Perfect band, with a spread that shrinks with
///   skill (so weaker bots hang some and throw some wild).
/// - **Batting:** when a pitch arrives it notes the time (its own clock, just like a phone), decides whether to
///   swing (stronger bots chase fewer balls) and which swing (`Baseball.SwingKind`): Power when a thinking bot is
///   ahead in the count, never with two strikes, now and then on a whim (more often the weaker it is); a
///   sacrifice bunt now and then with a runner on first or second and fewer than two outs (a good bunter pulls
///   back from a ball); Swing otherwise. It taps at the plate time plus a timing error (a bunt goes at the plate,
///   or is pulled back if the spoon misses the ball, as a phone does), with the spoon on the ball's crossing point
///   plus an error; the errors shrink with skill.
///   Fast and well-thrown pitches are harder for it too. The swing goes through the same validation as a
///   person's. A pitch it lets go is taken once it has passed.
/// - **Fielding:** when it runs the fielder (`FieldChance.by`, or with nobody named, while it is the pitcher) it
///   taps for every fielding chance at the moment the ball reaches the glove plus a timing error (one tap per
///   play, so two computer fielders never both try). With steering on it first runs there like a thumb would:
///   marks at 4 a second toward the glove after a reaction delay (0.6 s down to 0.15 s) with an aim error (4 down
///   to 0.5 units), stopping just before the circle; the weakest sometimes leave it to the auto-run.
/// - **Throwing:** when its catch opens a throw choice, it thinks a moment (quicker with skill) and throws to the
///   best base by the same race the host runs (`Baseball.bestThrow`); a weaker bot more often guesses a base or
///   lets the window run out (the usual throw). On a live play (base running) it never holds the ball: it throws
///   the moment it has it, to the best base or, with nobody to get, in (`Baseball.throwInBase`).
public struct BaseballBot: GameBot {
    public typealias Game = Baseball

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    /// Running the runners draws from its own stream, so a game where it never changes a play goes exactly as it
    /// would with base running off (pitches, swings and fielding draw the same numbers either way).
    private var runRng: GameRNG

    /// The aim phase being planned (keyed by the last pitch number) and when to throw.
    private var aimFor: Int?
    private var throwAt: TimeInterval = 0
    private var plannedAim: Baseball.Aim?

    /// The pitch being batted: when it arrived and the plan for it.
    private var batFor: Int?
    private var pitchArrived: TimeInterval = 0
    private var swingAt: TimeInterval?
    private var swingAim = Vec2.zero
    /// The swing it picked for this pitch (`planSwing`).
    private var swingKind = Baseball.SwingKind.swing
    private var done = false

    /// The fielding chance being played: when it arrived and when to tap.
    private var catchFor: Int?
    private var chanceArrived: TimeInterval = 0
    private var catchAt: TimeInterval = 0
    private var caught = false
    /// Whether a late try has been moved past a quick ball's wait in the glove (`Baseball.catchLate`).
    private var catchShifted = false
    /// The play its lay-out choice was made for (`layoutWill`).
    private var layoutFor: Int?
    /// Running the fielder on that chance: whether it steers at all, when its next mark is due (play clock), how
    /// far off the glove spot its thumb sits, and its marks' count.
    private var chaseSteers = false
    private var nextChaseAt: TimeInterval = 0
    private var chaseError = Vec2.zero
    private var chaseSeq = 0
    /// Cutting off a grounder on the stick (a person's seat it plays, `Baseball.cutRun`): when its thumb goes to the
    /// stick (play clock), how far along and across the ball's path it misjudges where it will meet it (field
    /// units), the last stick it sent, and when it sent it.
    private var cutStart: TimeInterval = 0
    private var cutError = Vec2.zero
    private var cutLast: Vec2?
    private var cutSentAt: TimeInterval = -1

    /// The throw choice being played: when to pick and the base (nil: let the window run out).
    private var throwFor: Int?
    private var pickAt: TimeInterval = 0
    private var pickBase: Int?
    private var pickSensible = false

    /// The play being run (base running): when its view arrived, when it next looks at its runners, the calls it
    /// has made (one each way per runner a play), and each runner's misjudgement this play.
    private var playFor: Int?
    private var playArrived: TimeInterval = 0
    private var nextRunLook: TimeInterval = 0
    private var runMade: Set<Int> = []
    private var runSeq = 0
    private var runError: [Int: Double] = [:]

    /// The pitch it is running the runners on while it is on its way (stealing): when its view arrived, and the
    /// steal it means to make (when, pitch clock, and who), if any.
    private var stealFor: Int?
    private var stealArrived: TimeInterval = 0
    private var stealPlan: (at: Double, runners: Int)?

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
        self.runRng = GameRNG(seed: seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x5EED)
    }

    // MARK: Skill knobs

    /// Spread (seconds) of the bot's swing timing at a 1 second pitch (faster pitches tighten the window, so
    /// the same spread misses more): never wider than `widestTiming`, so even the youngest level's computers
    /// time the ball about as well as a person does (see `widestTiming`).
    var timingSpread: Double {
        let widest = Self.widestTiming - Self.youngestTighter * max(1 - skill.level / 0.5, 0)
        return min(skill.scaled(weakest: 0.14, strongest: 0.04), widest)
    }
    /// The widest a computer batter's timing spreads (seconds at a 1 second pitch). The Nov 23 foul rules turn a
    /// swing more than about 0.62 of the timing window off into a foul (`Baseball.timingSpray`), which a person
    /// at the plate meets about three times in ten (the owner: it "feels decent"); the weakest computers spread
    /// 0.14, a whole window, and fouled off 42 % of what they met, struck out 491 times in 60 games and scored 3.0
    /// runs a game. Held to this, the youngest level fouls about 30 % (a person's share) and puts the ball in
    /// play; the levels that already timed it this well are unchanged.
    static let widestTiming = 0.09
    /// How much tighter still at the youngest level (eased off by the middle one), so the youngest level's
    /// computers put the ball in play rather than fouling it off.
    static let youngestTighter = 0.015
    /// Spread (zone units) of where it puts its spoon ring against the ball, up and down and side to side.
    var heightSpread: Double { skill.scaled(weakest: 0.26, strongest: 0.077) }
    var sideSpread: Double { skill.scaled(weakest: 0.25, strongest: 0.075) }
    /// Its swing pick (`Baseball.SwingKind`): the chance of a Power swing on a whim (not from the count), the
    /// chance per pitch it squares to bunt in a sacrifice spot (a runner on first or second, fewer than two outs,
    /// fewer than two strikes), and the chance it then pulls the spoon back from a ball.
    var powerWhim: Double { skill.scaled(weakest: 0.15, strongest: 0.05) }
    var buntRate: Double { skill.scaled(weakest: 0.06, strongest: 0.1) }
    var buntTake: Double { skill.scaled(weakest: 0.3, strongest: 0.9) }
    /// Chance to swing at a strike, and to chase a ball.
    var swingAtStrikes: Double { skill.scaled(weakest: 0.7, strongest: 0.9) }
    var chaseRate: Double { skill.scaled(weakest: 0.45, strongest: 0.12) }
    /// Spread of where it lets go of the wind-up gauge around the Perfect band's centre.
    var releaseSpread: Double { skill.scaled(weakest: 0.17, strongest: 0.045) }
    /// Spread (seconds) of its catch timing.
    var catchSpread: Double { skill.scaled(weakest: 0.22, strongest: 0.07) }
    /// Seconds it thinks before throwing, and the chance it works out the best base (otherwise it guesses one
    /// half the time and leaves it to the usual throw the other half).
    var throwThink: Double { skill.scaled(weakest: 1.0, strongest: 0.45) }
    var throwSense: Double { skill.scaled(weakest: 0.4, strongest: 0.95) }
    /// Running a fielder: seconds before its thumb goes down, how far (field units) off the glove spot it aims,
    /// and the chance it doesn't steer at all.
    var chaseReaction: Double { skill.scaled(weakest: 0.6, strongest: 0.15) }
    var chaseAimError: Double { skill.scaled(weakest: 4, strongest: 0.5) }
    var chaseSkip: Double { skill.scaled(weakest: 0.15, strongest: 0) }
    /// The chance it runs a dive down itself (which earns a fly ball's window, `Baseball.hustledDive`): most of the
    /// time at every level. (It was never for the weakest and half the time for the strongest, to keep the runs a
    /// game where they were: the weakest then left a catchable fly to a dive they mostly missed, a third of all
    /// their fly balls dropped, John, Nov 24. Their mistakes are now the misplays and throws their level rolls,
    /// `Baseball.computerLevel`.)
    var chaseDive: Double { skill.scaled(weakest: 0.65, strongest: 0.95) }
    /// The chance it lays out when its steered fielder ends up just out of reach (`Baseball.laysOut`); otherwise
    /// it lets the ball drop in. Weak computers rarely do.
    var layoutWill: Double { skill.scaled(weakest: 0.1, strongest: 0.8) }
    /// Marks a second while it steers.
    static let botChaseRate = 4.0
    /// Cutting off a grounder (a person's seat): seconds from the crack to its thumb pushing the stick (a child
    /// watches the ball come off the spoon first), and how far (field units) its read of where it meets the ball's
    /// path is off, along the path and across it.
    var cutReaction: Double { skill.scaled(weakest: 0.5, strongest: 0.22) }
    var cutAimError: Double { skill.scaled(weakest: 2.4, strongest: 0.6) }
    /// Stealing: seconds into the pitch before it means to send its runners; how slow off the mark it can be after
    /// that (seconds, without allowing for it: the weakest often go after the pitcher has let go, a late jump that
    /// is mostly thrown out); how far off (seconds) its read of the race with the catcher's throw is; the margin it
    /// wants over an average throw; how much it minds the outs and the count (`stealSituation`); and the chance it
    /// goes when it reads the steal as on. The weakest seldom go, and are thrown out more often than not; the
    /// strongest go far more, on the pitches that leave them `stealMargin` to spare against an average throw, and
    /// are nearly always safe. In between, both rise together (`testComputersStealBySkill`).
    var stealReaction: Double { skill.scaled(weakest: 0.45, strongest: 0.12) }
    var stealSlip: Double { 0.05 + 0.9 * (1 - skill.level) * (1 - skill.level) }
    var stealJudgement: Double { 0.04 + 0.36 * (1 - skill.level) * (1 - skill.level) }
    var stealMargin: Double { skill.scaled(weakest: 0, strongest: 0.06) }
    var stealCaution: Double { skill.scaled(weakest: 0.2, strongest: 1) }
    var stealWill: Double { 0.02 + 0.83 * pow(max(skill.level, 0), 2) }
    /// Stealing third or home (`stealDeep`): the catcher's throw to third is the shortest and home is only a tag, so
    /// it wants this much more to spare (seconds; a little even at the top, against a quick release) and, below the
    /// top, keeps only `stealDeepWill` of its will. Below the top they go for third far less often than for second,
    /// the weakest hardly ever, and from middling skill up a steal of third is safe above the break-even (about 7
    /// in 10; `testComputersStealThirdBySkill`).
    var stealDeepMargin: Double { skill.scaled(weakest: 0.5, strongest: 0.05) }
    var stealDeepWill: Double { skill.scaled(weakest: 0.2, strongest: 1) }
    /// The extra margin it wants for a send whose lead runner goes to `target` (2 second, 3 third, 4 home).
    func stealDeep(_ target: Int) -> Double { target >= 3 ? stealDeepMargin : 0 }

    public mutating func act(_ ctx: BotContext<Baseball>) -> BotDecision<Baseball.Action> {
        let view = ctx.publicView
        guard !view.finished else { return .wait }
        switch view.phase {
        case .aim where view.pitcher == me:
            if aimFor != view.pitchNumber {
                aimFor = view.pitchNumber
                throwAt = ctx.now + Double.random(in: 0.9...2.0, using: &rng)
                plannedAim = chooseAim(view)
            }
            guard ctx.now >= throwAt, let aim = plannedAim else { return .wait }
            plannedAim = nil
            return .play(.pitch(aim))
        case .pitch where view.batter == me:
            guard let pitch = view.pitch else { return .wait }
            if batFor != pitch.number {
                batFor = pitch.number
                pitchArrived = ctx.now
                done = false
                planSwing(pitch, view: view)
            }
            guard !done else { return .wait }
            let t = ctx.now - pitchArrived
            if swingKind == .bunt {
                // Squared round: the bunt meets the ball as it arrives if it is in the level spoon's bowl;
                // otherwise the spoon comes back and it is a take (as a phone does, `BaseballClient.takeIfPassed`).
                guard t >= pitch.plateTime else { return .wait }
                done = true
                let bunt = Baseball.Swing(pitch: pitch.number, time: pitch.plateTime, height: swingAim.y,
                                          x: swingAim.x, kind: .bunt, left: view.batsLeft == true)
                guard Baseball.contact(pitch: pitch, swing: bunt, difficulty: view.level) != nil else {
                    return .play(.take(pitch.number))
                }
                return .play(.swing(bunt))
            }
            if let at = swingAt {
                guard t >= at else { return .wait }
                done = true
                return .play(.swing(Baseball.Swing(pitch: pitch.number, time: t, height: swingAim.y, x: swingAim.x,
                                                   kind: swingKind, left: view.batsLeft == true)))
            }
            guard t >= pitch.plateTime + 0.25 else { return .wait }
            done = true
            return .play(.take(pitch.number))
        case .pitch where view.stealBy == me:
            guard let pitch = view.pitch, view.steal == nil else { return .wait }
            if stealFor != pitch.number {
                stealFor = pitch.number
                stealArrived = ctx.now
                stealPlan = planSteal(view, pitch: pitch)
            }
            let t = ctx.now - stealArrived
            guard let plan = stealPlan, t >= plan.at else { return .wait }
            stealPlan = nil
            guard t < pitch.plateTime - 0.05 else { return .wait }
            return .play(.run(Baseball.RunCall(pitch: pitch.number, seq: 1, runners: plan.runners, go: true, time: t)))
        case .play:
            if playFor != view.pitchNumber {
                playFor = view.pitchNumber
                playArrived = ctx.now
                runMade = []
                runSeq = 0
                runError = [:]
                nextRunLook = -1
            }
            if let run = view.run, run.by == me, let call = runCall(view, run: run, now: ctx.now) {
                return .play(.run(call))
            }
            if let choice = view.throwChoice, choice.thrower == me, let chance = view.chance {
                return pickThrow(view, choice: choice, chance: chance, now: ctx.now)
            }
            // The chance is the bot's when it runs this fielder, or (nobody running it) when it is the pitcher.
            guard let chance = view.chance, chance.by.map({ $0 == me }) ?? (view.pitcher == me) else { return .wait }
            if catchFor != view.pitchNumber {
                catchFor = view.pitchNumber
                chanceArrived = ctx.now
                caught = false
                catchShifted = false
                // Diving catches are harder to time than routine ones.
                let spread = catchSpread * (chance.dive ? 1.3 : 1)
                // Never after the host has stopped waiting (that tap would only be turned away).
                catchAt = min(max(0.05, chance.time + gaussian() * spread),
                              chance.time + chance.window + Baseball.fieldGrace - 0.1)
                if chance.by == me { planChase(chance) }
                if chance.by == me, chance.cutUntil != nil { planCut() }
            }
            // A grounder on a person's seat: cut it off on the stick (`Baseball.cutRun`), nothing else to press.
            if chance.by == me, chance.cutUntil != nil {
                return cutMark(view, chance: chance, now: ctx.now).map { .play(.chase($0)) } ?? .wait
            }
            if chance.by == me, let mark = chaseMark(view, chance: chance, now: ctx.now) {
                return .play(.chase(mark))
            }
            // Once the run is fixed (the band open), a fielder just out of reach: dive for it, or let it drop.
            if chance.by == me, !caught, layoutFor != view.pitchNumber,
               ctx.now - chanceArrived >= Baseball.chaseBandOpens(chance) {
                layoutFor = view.pitchNumber
                if Baseball.laysOut(route: view.route ?? [], chance: chance),
                   Double.random(in: 0..<1, using: &rng) >= layoutWill {
                    caught = true
                }
            }
            // A routine ball is caught by the host as it gets there, for a computer as for a person
            // (`Baseball.autoCatch`): the computer only ever tries for a dive.
            if Baseball.catchesItself(chance, route: view.route ?? []) { return .wait }
            guard !caught, ctx.now - chanceArrived >= catchAt else { return .wait }
            // A computer reacts at once: its timing is spread round the ball's arrival, as it always was. A quick
            // ball waits in the glove for a person's try (`Baseball.catchLate`); a computer that would have been
            // late past the window it is judged by is late past that wait too, by as much, so it misses where it
            // always missed (the same misplay touch), and its catches stay as they were.
            if !catchShifted {
                catchShifted = true
                let window = Baseball.catchWindow(chance, route: view.route ?? [])
                let wait = Baseball.catchLate(chance, window: window) - window
                if wait > 0, catchAt > chance.time + window {
                    catchAt += wait
                    return .wait
                }
            }
            caught = true
            return .play(.field(Baseball.CatchAttempt(pitch: view.pitchNumber, time: ctx.now - chanceArrived)))
        default:
            return .wait
        }
    }

    /// Running the fielder (when the host gave it this chance): after a reaction delay it holds its "thumb" a
    /// little off the glove spot (the error shrinks with skill) and moves it there `botChaseRate` times a second
    /// until the band opens, then keeps holding, so its catch tap is the lift. The weakest bots sometimes just let
    /// the fielder run by itself, and a dive it mostly leaves to the fielder (`chaseDive`).
    private mutating func planChase(_ chance: Baseball.FieldChance) {
        chaseSeq = 0
        let steers = Double.random(in: 0..<1, using: &rng) >= chaseSkip
        let runsDive = Double.random(in: 0..<1, using: &rng) < chaseDive
        chaseSteers = steers && (!chance.dive || runsDive)
        nextChaseAt = max(0, chaseReaction + Double.random(in: -0.08...0.08, using: &rng))
        let error = chaseAimError * 0.7
        chaseError = Vec2(gaussian() * error, gaussian() * error)
    }

    /// The next steering mark, when one is due.
    private mutating func chaseMark(_ view: Baseball.PublicView, chance: Baseball.FieldChance,
                                    now: TimeInterval) -> Baseball.ChaseMark? {
        let t = now - chanceArrived
        // A beat before the band opens it stops moving its thumb (marks after that change nothing).
        guard chaseSteers, t >= nextChaseAt, t < Baseball.chaseBandOpens(chance) - 0.05 else { return nil }
        nextChaseAt = t + 1 / Self.botChaseRate
        let at = Baseball.steeredPosition(route: view.route ?? [], fielder: chance.fielder, chance: chance, at: t)
        let goal = chance.point + chaseError
        let d = goal - at
        let target = d.length > Baseball.chaseLeash ? at + d * (Baseball.chaseLeash / d.length) : goal
        chaseSeq += 1
        return Baseball.ChaseMark(pitch: view.pitchNumber, seq: chaseSeq, time: t, target: target)
    }

    /// Cutting off a grounder: its reaction and its misjudgement for this ball.
    private mutating func planCut() {
        cutStart = max(0.1, cutReaction + Double.random(in: -0.08...0.08, using: &rng))
        cutError = Vec2(gaussian() * cutAimError, gaussian() * cutAimError * 0.5)
        cutLast = nil
        cutSentAt = -1
    }

    /// The next stick mark while it cuts off a grounder, as a child with a phone would push it: let go at first
    /// (the phone opens the run so; the fielder's automatic first move goes on, `Baseball.cutAutoPace`), then,
    /// after its reaction, pushed full toward where it reckons it meets the
    /// ball's path (the first point on it it can get to before the ball, off by its misjudgement), easing off as it
    /// gets there and let go on the spot. Sent at most `chaseSendRate` a second, only for a real change.
    private mutating func cutMark(_ view: Baseball.PublicView, chance: Baseball.FieldChance,
                                  now: TimeInterval) -> Baseball.ChaseMark? {
        let t = now - chanceArrived
        let route = view.route ?? []
        guard t < Baseball.steerUntil(chance) - 0.02, Baseball.cutScoop(route: route, chance: chance).map({ $0.time > t })
                ?? true else { return nil }
        guard t - cutSentAt >= 1 / Baseball.chaseSendRate - 1e-9 else { return nil }
        var sent = Vec2.zero
        if t >= cutStart {
            let at = Baseball.steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: t)
            if let meet = Baseball.cutMeeting(chance, from: at, at: t) {
                let goal = meet.point + meet.along * cutError.x + Vec2(meet.along.y, -meet.along.x) * cutError.y
                sent = Baseball.stickToward(goal, from: at)
            }
        }
        if let last = cutLast {
            let still = sent.length < 1e-9, wasStill = last.length < 1e-9
            if still && wasStill { return nil }
            if still == wasStill, (sent - last).length < Baseball.stickSendChange { return nil }
        }
        cutLast = sent
        cutSentAt = t
        chaseSeq += 1
        return Baseball.ChaseMark(pitch: view.pitchNumber, seq: chaseSeq, time: t, stick: sent)
    }

    /// Running the runners (base running, the live play): after a reaction delay it looks at them every `runLook`
    /// seconds, lead runner first. A runner it could send on goes when the race there looks safe by `runDaring` (by
    /// its own reckoning, off by up to `runJudgement`) against where the ball is and when it can be thrown
    /// (`Baseball.liveBall`, `Baseball.liveRunMargin`); one running for a base the throw looks sure to beat them to
    /// comes back. On a fly it waits for the catch, then tags up the same way. Each send (a runner to a base) at
    /// most once a play, so it never dithers.
    private mutating func runCall(_ view: Baseball.PublicView, run: Baseball.RunPlay,
                                  now: TimeInterval) -> Baseball.RunCall? {
        let t = now - playArrived
        if nextRunLook < 0 { nextRunLook = runReaction + Double.random(in: 0...0.2, using: &runRng) }
        // (A tolerance: the look lands on a host step, and the clock's rounding at another pace mustn't move it.)
        // Caught in a rundown: it jukes, away from the ball and back once it is in the glove ahead (every step:
        // a turn too late is a tag; `Baseball.rundownSteer`, the same as auto running's).
        if run.done == nil, let want = Baseball.rundownSteer(run, at: t), let rd = run.liveRundown {
            runSeq += 1
            return Baseball.RunCall(pitch: view.pitchNumber, seq: runSeq, runner: rd.start, go: want == rd.high,
                                    time: t, to: want)
        }
        guard t >= nextRunLook - 1e-6 else { return nil }
        nextRunLook = t + Self.runLook
        guard run.done == nil, (run.calls ?? 0) < Baseball.runCallCap - 1,
              let ball = Baseball.liveBall(chance: view.chance, choice: view.throwChoice, hit: view.hit, run: run,
                                           at: t) else { return nil }
        // The lead runner first: a runner behind can only go where the one ahead has left.
        for leg in run.runners(at: t).reversed() where leg.inPlay {
            let start = leg.start
            if runError[start] == nil { runError[start] = Self.gaussian(&runRng) * runJudgement }
            let error = runError[start] ?? 0
            let ahead = leg.running(at: t) ? leg.goal + 1 : Int(floor(leg.spot(at: t) + 1e-6)) + 1
            if ahead <= 4, !runMade.contains(start * 8 + ahead),
               let margin = Baseball.liveRunMargin(run, ball: ball, runner: start, to: ahead, at: t),
               margin + error > runDaring {
                runMade.insert(start * 8 + ahead)
                runSeq += 1
                return Baseball.RunCall(pitch: view.pitchNumber, seq: runSeq, runner: start, go: true, time: t)
            }
            if leg.running(at: t), Double(leg.goal) > leg.spot(at: t), !runMade.contains(start * 8),
               let margin = Baseball.liveRunMargin(run, ball: ball, runner: start, to: leg.goal, at: t),
               margin + error < -runDaring - 0.4,
               !Baseball.liveChoices(run, runners: 1 << start, go: false, pitch: view.pitchNumber, at: t).isEmpty {
                runMade.insert(start * 8)
                runSeq += 1
                return Baseball.RunCall(pitch: view.pitchNumber, seq: runSeq, runner: start, go: false, time: t)
            }
        }
        return nil
    }

    /// Running the runners: seconds before it first looks, how wrong it may judge a race (seconds), and the time to
    /// spare it wants before it sends a runner.
    var runReaction: Double { skill.scaled(weakest: 0.8, strongest: 0.3) }
    var runJudgement: Double { skill.scaled(weakest: 0.35, strongest: 0.1) }
    /// (It was 0.35 down to 0.2: only sure things, so plays at the bag were seldom close, `BaseballPlaysBotTests`.
    /// Bolder still, 0.2 down to 0.05, put the youngest's double plays outside `BaseballFlightBalanceTests`' band.)
    var runDaring: Double { skill.scaled(weakest: 0.28, strongest: 0.12) }
    /// How often it looks at its runners.
    static let runLook = 0.3

    /// The throw: planned once per play, sent when its think time is up (never after the window closes).
    private mutating func pickThrow(_ view: Baseball.PublicView, choice: Baseball.ThrowChoice,
                                    chance: Baseball.FieldChance, now: TimeInterval) -> BotDecision<Baseball.Action> {
        if throwFor != view.pitchNumber {
            throwFor = view.pitchNumber
            let think = throwThink + Double.random(in: -0.15...0.15, using: &rng)
            // Live (base running): the runners run while it thinks, so a computer throws as the ball is in hand.
            pickAt = view.run != nil ? choice.opens : min(choice.opens + max(0.2, think), choice.lastPick - 0.15)
            pickSensible = false
            if Double.random(in: 0..<1, using: &rng) < throwSense {
                pickBase = Self.sensibleThrow(view, choice: choice, chance: chance)
                pickSensible = true
            } else if Double.random(in: 0..<1, using: &rng) < 0.5 {
                pickBase = choice.targets.randomElement(using: &rng)
            } else {
                pickBase = nil
            }
            // Live: a computer never holds the ball, so it always throws (below).
            if view.run != nil, pickBase == nil {
                pickBase = choice.auto
                pickSensible = true
            }
        }
        // A live play's throw may come without a catch of its own (a loose ball picked up): its clock is the play's.
        let t = now - (view.run != nil ? playArrived : chanceArrived)
        if view.run != nil {
            // Live: it throws the moment it has the ball (the ball leaves at the fielder's own release,
            // `Baseball.liveRelease`): to the best base as of now, or with nobody to get, in (`ThrowChoice.auto`,
            // `Baseball.throwInBase`). A weaker one sometimes throws to another lit base instead.
            // Nobody on the way (a fly caught with the bases empty, everyone standing on a bag): no throw at all.
            // Nobody a throw would get: only an outfielder throws it in (`Baseball.throwInUseful`); an infielder
            // keeps it, and throws once a runner breaks and a throw would get them.
            guard let guess = pickBase, t >= chance.time, t <= choice.lastPick, let run = view.run, run.anyoneToGet,
                  Baseball.throwInUseful(from: chance.point)
                    || Baseball.bestLiveThrow(Baseball.fielderView(run, at: t), from: chance.point,
                                              leaves: max(t, Baseball.liveRelease(chance)),
                                              fielder: chance.fielder) != nil
                    || Baseball.contestedThrow(Baseball.fielderView(run, at: t), from: chance.point,
                                               leaves: max(t, Baseball.liveRelease(chance)),
                                               fielder: chance.fielder) != nil else {
                return .wait
            }
            let base = !pickSensible && choice.targets.contains(guess) ? guess : choice.auto
            pickBase = nil
            return .play(.throwTo(Baseball.ThrowAttempt(pitch: view.pitchNumber, base: base, time: t)))
        }
        guard let base = pickBase, t >= pickAt - 1e-6 else { return .wait }
        pickBase = nil
        return .play(.throwTo(Baseball.ThrowAttempt(pitch: view.pitchNumber, base: base, time: t)))
    }

    /// The base it throws to when it works out the best one (`throwSense`), from what its phone shows: on a live
    /// play the host's own throw if nobody picks (`ThrowChoice.auto`, `Baseball.bestLiveThrow`: the throw pad's star
    /// too), otherwise `Baseball.bestThrow`.
    static func sensibleThrow(_ view: Baseball.PublicView, choice: Baseball.ThrowChoice,
                              chance: Baseball.FieldChance) -> Int {
        if view.run != nil { return choice.auto }
        return Baseball.bestThrow(chance: chance, choice: choice, bases: view.bases, outs: view.outs)
    }

    /// What the outs and the count add to the margin it wants (seconds), weighed by its `stealCaution` (the
    /// weakest hardly notice): thrown out with two outs ends the inning, so it wants a surer steal; with two strikes
    /// and fewer outs a strikeout and a throw-out are two outs on one pitch. (With two outs and two strikes a
    /// strikeout ends the inning before any throw, so the strikes add nothing then.)
    func stealSituation(_ view: Baseball.PublicView) -> Double {
        var extra = 0.0
        if view.outs >= Baseball.outsPerHalf - 1 {
            extra = 0.08
        } else if view.strikes >= Baseball.strikesForOut - 1 {
            extra = 0.05
        }
        return extra * stealCaution
    }

    /// Whether to steal on this pitch, and with whom, as soon as it has read the pitch (`stealReaction`): of
    /// everyone who can go (`Baseball.stealable`) and each runner who can go alone, the send whose lead runner has
    /// the most to spare against an average throw (the same race the host runs, `Baseball.stealRace`, from a Go
    /// that waits for the release); it goes if its read of that (off by its `stealJudgement`) leaves its
    /// `stealMargin` and what the situation asks (`stealSituation`), and it has the will. The Go then lands up to
    /// `stealSlip` later than it meant. Draws only from its running stream.
    mutating func planSteal(_ view: Baseball.PublicView, pitch: Baseball.PitchRecord) -> (at: Double, runners: Int)? {
        let all = Baseball.stealable(0b1110, bases: view.bases)
        guard all != 0 else { return nil }
        let at = stealReaction + Double.random(in: 0...0.1, using: &runRng)
        let read = Self.gaussian(&runRng) * stealJudgement
        let will = Double.random(in: 0..<1, using: &runRng)
        let slip = Double.random(in: 0...stealSlip, using: &runRng)
        guard at + slip < pitch.plateTime - 0.1 else { return nil }
        var sends = [all]
        for base in 1...3 where all & (1 << base) != 0 {
            let alone = Baseball.stealable(1 << base, bases: view.bases)
            if alone != 0, !sends.contains(alone) { sends.append(alone) }
        }
        // The send with the most to spare over what it wants for its lead runner's base (`stealDeep`).
        var best: (runners: Int, spare: Double, deep: Bool)?
        for runners in sends {
            guard let lead = (1...3).last(where: { runners & (1 << $0) != 0 }) else { continue }
            let steal = Baseball.Steal(pitch: pitch.number, runners: runners, time: at)
            guard let ballAt = Baseball.stealRace(steal, pitch: pitch, bases: view.bases, outs: view.outs,
                                                  strikeout: false).outAt else { continue }
            let spare = ballAt + Baseball.runnerTie - Baseball.stealArrive(steal, base: lead) - stealDeep(lead + 1)
            if best.map({ spare > $0.spare }) ?? true { best = (runners, spare, lead + 1 >= 3) }
        }
        guard let best, best.spare + read > stealMargin + stealSituation(view),
              will < stealWill * (best.deep ? stealDeepWill : 1) else { return nil }
        return (at + slip, best.runners)
    }

    private mutating func chooseAim(_ view: Baseball.PublicView) -> Baseball.Aim {
        let r = Double.random(in: 0..<1, using: &rng)
        let kind: Baseball.PitchKind
        if skill.level < 0.3 {
            kind = r < 0.6 ? .simmer : r < 0.85 ? .swirl : .sizzler
        } else {
            kind = r < 0.38 ? .sizzler : r < 0.7 ? .swirl : .simmer
        }
        let corner = skill.scaled(weakest: 0.15, strongest: 0.75)
        var x = Double.random(in: -corner...corner, using: &rng)
        // Low pitches are hard to lift: better pitchers live down in the zone.
        let low = skill.scaled(weakest: 0, strongest: 0.45)
        var y = Double.random(in: -corner...corner, using: &rng) - low
        // Ahead in the count, a smart pitcher wastes one just off the plate.
        if view.strikes > view.balls, Double.random(in: 0..<1, using: &rng) < skill.scaled(weakest: 0, strongest: 0.5) {
            x = (x >= 0 ? 1 : -1) * 1.25
            y = Double.random(in: -1.3...0.2, using: &rng)
        }
        y = min(max(y, -Baseball.aimLimit), Baseball.aimLimit)
        // Weaker bots tend to let go a touch early (hanging it) rather than boil over.
        let lean = skill.scaled(weakest: -0.04, strongest: 0)
        let release = min(max(kind.sweetSpot + lean + gaussian() * releaseSpread, 0), 1)
        var aim = BaseballClient.aim(kind: kind, target: Vec2(x, y), release: release)
        // Its level goes with the pitch: how steady its fielders are is the host's to roll (`computerLevel`).
        aim.level = Baseball.round(skill.level, 3)
        return aim
    }

    private mutating func planSwing(_ pitch: Baseball.PitchRecord, view: Baseball.PublicView) {
        swingKind = .swing
        // A quicker pitch gives less time to read, and a big break is harder to follow.
        let read = (1.45 - 0.45 * pitch.flight) * (pitch.breakScale > 1 ? 1.15 : 1)
        let limit = Baseball.batLimit
        // A sacrifice bunt: a runner on first or second, fewer than two outs and not two strikes (a foul bunt then
        // would waste the at-bat). It squares round; a better bunter pulls back from a ball.
        let sacrifice = view.bases & 3 != 0 && view.outs < 2 && view.strikes < Baseball.strikesForOut - 1
        if sacrifice, Double.random(in: 0..<1, using: &rng) < buntRate {
            swingAt = nil
            if !pitch.isStrike, Double.random(in: 0..<1, using: &rng) < buntTake { return }
            swingKind = .bunt
            swingAim = Vec2(min(max(pitch.x + gaussian() * sideSpread * read, -limit), limit),
                            min(max(pitch.y + gaussian() * heightSpread * read, -limit), limit))
            return
        }
        let swings = pitch.isStrike
            ? Double.random(in: 0..<1, using: &rng) < swingAtStrikes
                || view.strikes == Baseball.strikesForOut - 1 && skill.level > 0.5
            : Double.random(in: 0..<1, using: &rng) < chaseRate
        guard swings else {
            swingAt = nil
            return
        }
        swingAt = max(Baseball.windup + 0.1, pitch.plateTime + gaussian() * timingSpread * read)
        swingAim = Vec2(min(max(pitch.x + gaussian() * sideSpread * read, -limit), limit),
                        min(max(pitch.y + gaussian() * heightSpread * read, -limit), limit))
        // Power from the count: a thinking bot goes for it when ahead (a hitter's count), and never with two
        // strikes, where a whiff is the out; otherwise Swing, with now and then a Power swing just because (more
        // often the weaker it is, as a child presses the big one).
        let thinks = Double.random(in: 0..<1, using: &rng) < skill.scaled(weakest: 0.25, strongest: 0.85)
        let whim = Double.random(in: 0..<1, using: &rng) < powerWhim
        if thinks && view.strikes == Baseball.strikesForOut - 1 {
            swingKind = .swing
        } else if thinks && view.balls > view.strikes {
            swingKind = .power
        } else {
            swingKind = whim ? .power : .swing
        }
    }

    /// Roughly normal noise with unit spread (sum of uniforms).
    private mutating func gaussian() -> Double { Self.gaussian(&rng) }

    private static func gaussian(_ rng: inout GameRNG) -> Double {
        var sum = 0.0
        for _ in 0..<4 { sum += Double.random(in: -1...1, using: &rng) }
        return sum * 0.866
    }
}

extension Baseball: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> BaseballBot {
        BaseballBot(me: me, skill: skill, seed: seed)
    }

    public static var botSupport: BotSupport { BotSupport(opponents: 1...3, defaultOpponents: 1) }
}
