import Foundation
import GameCore
import RealtimeKit
import Observation
#if canImport(simd)
import simd
#endif

/// The phone side of Spoon Ball, platform-free so it is tested: remembers when each pitch and play view arrived
/// (every animation is timed from that, on this phone's own clock), holds my spoon's spot on the zone and whether I
/// am squared to bunt, and turns my tap on Swing or Power (or a squared bunt meeting the ball) into a `Swing` judged
/// right here (so contact feels instant even over a FaceTime call), judges my catch tap the same way, and runs the pitcher's wind-up gauge.
@Observable
public final class BaseballClient {
    public let me: PlayerID
    public private(set) var view: Baseball.PublicView?

    /// When the current pitch view arrived (local seconds) and which pitch it is.
    public private(set) var pitchArrival: Double = 0
    public private(set) var pitchSeen: Int?
    /// When the current play began on this phone, and a key for it (pitch number + call). For a ball I hit, the
    /// play began when I swung (the host's play arrives a moment later and carries on from there). Otherwise when
    /// the play view arrived (fielders and runners run on this clock, so it never starts early for them).
    public private(set) var playArrival: Double = 0
    /// When the current play's view actually arrived here (local seconds); at or after `playArrival`.
    public private(set) var playViewArrival: Double = 0
    private var playKey: String?
    /// Whether this play opened with a fielding chance on this phone, and how long after the ball reached the
    /// glove (or, after a throw choice, after the throw left the hand) the settled play arrived (the host waits
    /// out the window and the call's lag before it decides).
    private var playOpenedWithChance = false
    public private(set) var settleDelay: Double = 0
    /// When the current aim / switch-sides phase began here.
    public private(set) var phaseArrival: Double = 0
    private var phaseKey: String?

    /// My swing on the current pitch (sent once), when I swung here, and the contact it made.
    public private(set) var mySwing: Baseball.Swing?
    public private(set) var mySwingAt: Double?
    public private(set) var myContact: Baseball.Contact?
    /// My contact's preview (`myPreview`) fielded as the host would field it, without the host's spread or its
    /// coin flips (`Baseball.fieldBall`, `Baseball.fieldingChance`; with real flight, `Baseball.flightPlay`): what
    /// the camera follows on my own phone before the host's play arrives. Worked out once, at the swing (nil: a
    /// miss or a foul).
    public private(set) var myGuess: Guess?

    /// A guess at the play my contact makes: a fielding chance (the play waits on a tap) or, with none, the
    /// settled play.
    public struct Guess: Equatable, Sendable {
        public var chance: Baseball.FieldChance?
        public var hit: Baseball.HitRecord?
    }
    /// The take sent for this pitch (once).
    private var tookPitch: Int?

    /// My tap on the current fielding chance (one per play), when I made it here and whether it was in time.
    public private(set) var myCatch: Baseball.CatchAttempt?
    public private(set) var myCatchAt: Double?
    public private(set) var myCatchMade: Bool?
    /// The chance my tap was made on, as it was then: how the tap went (`myCatchFeel`) is judged against it, not
    /// against a loose ball's pick-up the view carries as its chance later in the play (which judged a bobble
    /// as "Too early" for as long as the pick-up was up).
    @ObservationIgnored public private(set) var myCatchChance: Baseball.FieldChance?
    /// The catch window my tap was judged against (`Baseball.catchWindow` with the run as this phone had it then),
    /// kept as it was: the host's route, when the settled play lands, can judge the window differently.
    public private(set) var myCatchWindow: Double?
    /// For a dive, how far before the ball its window opened (`Baseball.diveWindow`; nil: as far as `myCatchWindow`).
    @ObservationIgnored var myCatchEarly: Double?
    /// My try was a press a beat early that waited for the window (`tryOrWait`): made just inside the window's
    /// edge, it still counts as a clean catch here (it was made where it was on purpose).
    @ObservationIgnored var myCatchWaited = false
    /// When (play-clock seconds) the host's call on the current fielding chance arrived here: the throw choice a
    /// catch opens, or the settled play (nil while the chance is still open, and on a play with no chance).
    public private(set) var chanceCallAt: Double?
    /// When I last tapped too early for the open chance (ignored, so I can still tap in time): the HUD says "Wait
    /// for it" for a moment.
    public internal(set) var earlyTapAt: Double?
    /// My pick on the current throw choice (one per play).
    public internal(set) var myThrow: Baseball.ThrowAttempt?
    /// My throw down on a steal (`throwOnSteal`): the pitch it was on, and when I tapped (pitch clock).
    public internal(set) var myStealThrow: (pitch: Int, at: Double)?
    /// When the current play's throw choice first reached this phone (the throw pad came up), if it has.
    public private(set) var throwChoiceAt: Double?
    /// When each touch came down on the throw pad this play (this phone's clock, oldest first; the last few only),
    /// for the mash check (`padTouchGap`).
    public private(set) var padTouches: [Double] = []
    /// Where the 3D camera is this frame (the scene sets it as it moves), so the throw targets drawn over the field
    /// project the bases through the shot actually on screen. Not observed: it changes every frame, and the
    /// targets redraw on their own timeline.
    @ObservationIgnored public var cameraShot: SpoonBallFraming.Shot?
    /// Base running on this phone (`RunnerDesk`): my calls on the way to the host, drawn at once.
    @ObservationIgnored var runDesk = RunnerDesk()
    /// Where the scene last drew each runner and fielder, and how fast they were going (`followedRunners`).
    @ObservationIgnored var follow = SceneFollow()
    /// The last settled play's throw call (`throwCall(for:run:)`), and the play it was worked out for.
    @ObservationIgnored private var throwCallMemo: (pitch: Int, hit: Baseball.HitRecord, run: Baseball.RunPlay?,
                                                    call: Baseball.ThrowCall?)?

    public init(me: PlayerID) {
        self.me = me
    }

    // MARK: Views

    /// `Baseball.throwCall` for the play `hit` on the current pitch, worked out once per view rather than every
    /// frame: the field calls, the claimed outs, the celebration and the call slot all read this one.
    public func throwCall(for hit: Baseball.HitRecord, run: Baseball.RunPlay?) -> Baseball.ThrowCall? {
        let pitch = view?.pitchNumber ?? -1
        if let memo = throwCallMemo, memo.pitch == pitch, memo.hit == hit, memo.run == run { return memo.call }
        let call = Baseball.throwCall(hit, run: run)
        throwCallMemo = (pitch, hit, run, call)
        return call
    }

    public func receive(_ view: Baseball.PublicView, at now: Double) {
        self.view = view
        let key = "\(view.phase.rawValue)-\(view.pitchNumber)-\(view.inning)-\(view.half)-\(view.outs)-\(view.balls)-\(view.strikes)"
        if key != phaseKey {
            phaseKey = key
            phaseArrival = now
        }
        if view.phase == .pitch, let pitch = view.pitch, pitch.number != pitchSeen {
            pitchSeen = pitch.number
            pitchArrival = now
            if view.batter == me {
                pitchesFaced += 1
                // The teaching ghost is for the wait before my first pitch only.
                if let start = ghostStart, !ghostDone {
                    if now - start < SpoonBallAimDemo.ghostAimSeconds { ghostEase = (batAim, now) }
                    ghostDone = true
                }
            }
            mySwing = nil
            mySwingAt = nil
            myContact = nil
            myGuess = nil
        }
        if view.phase != .pitch && view.phase != .play {
            // The last swing is over once the next pitch is being aimed.
            mySwing = nil
            mySwingAt = nil
            myContact = nil
            myGuess = nil
        }
        // Toggle bunt stays on for the at-bat (the swing buttons greyed say so on every pitch); a new at-bat (a
        // fresh count, or someone else batting) starts with it off, so nobody begins one squared without knowing.
        if view.batter != me || view.finished {
            squared = false
            pressedSwing = nil
        } else if view.phase == .aim, view.balls == 0, view.strikes == 0, squareResetFor != view.pitchNumber {
            squareResetFor = view.pitchNumber
            squared = false
        }
        // Every pitch starts with the spoon in the middle of the zone (or where a thumb already on the stick
        // points), so it never begins the next pitch where the last swing left it, off the zone.
        if view.batter == me, !view.finished, view.phase == .aim, aimResetFor != view.pitchNumber {
            aimResetFor = view.pitchNumber
            batAim = aimStick.map(SpoonBallAimStick.spot(for:)) ?? .zero
        }
        if view.batter == me, !view.finished, view.phase == .aim, pitchesFaced == 0, !ghostDone, ghostStart == nil {
            ghostStart = now
        }
        // A live play's missed ball while it is loose: the view of its pick-up no longer carries it, and the camera
        // goes on framing the pick-up as it framed the loose ball (`SpoonBallFraming.Play.missed`).
        if view.phase == .play, view.run != nil, view.chance == nil, let hit = view.hit, hit.chance != nil,
           hit.fielded == false, hit.throwTo == nil {
            looseMiss = (view.pitchNumber, hit)
        }
        if view.phase == .play {
            // A foul pop-up nobody caught (`PublicView.foul`) is still the play its chance opened, though the call
            // has gone from in play to foul: its clock, the catch try and the settle carry on through it.
            let call = view.foul != nil ? Baseball.Call.inPlay : view.call
            let key = "\(view.pitchNumber)-\(call?.rawValue ?? "")"
            if key != playKey {
                playKey = key
                // My own hit: the ball left the spoon when I swung (a pending chance and the settled play that
                // follows share this key, so the clock carries on through both).
                playViewArrival = now
                if let at = mySwingAt, myContact != nil, view.swing?.pitch == mySwing?.pitch, now - at < 1.5 {
                    playArrival = at
                } else {
                    // Everyone else's play starts when it arrives: fielders and runners are timed on this clock, so
                    // starting it earlier would eat into a fielding chance. The drawn ball eases from where this
                    // phone had the pitch onto the hit instead (`BaseballWorld3D`).
                    playArrival = now
                    // A home run first heard of once its runs are on the board (the view at contact was lost): the
                    // ball has cleared the wall by now (`Baseball.homeRunClears`), so the trot is that far along.
                    if let hit = view.hit, hit.kind == .homeRun, hit.counted != nil, view.call == .inPlay {
                        playArrival = now - Baseball.homeRunClears(hit)
                    }
                }
                myCatch = nil
                myCatchAt = nil
                myCatchMade = nil
                myCatchChance = nil
                myCatchWindow = nil
                myCatchEarly = nil
                myCatchWaited = false
                myCatchReached = nil
                earlyTapAt = nil
                myThrow = nil
                throwChoiceAt = nil
                padTouches = []
                resetChase()
                playOpenedWithChance = view.chance != nil
                chanceCallAt = nil
                settleDelay = 0
            } else if playOpenedWithChance, let anchor = Self.settleAnchor(view),
                      view.hit?.throwAt != nil || throwChoiceAt == nil {
                // The settled play for the chance this phone has been showing: the ball has been held at the glove
                // since the moment (or in the hand since the throw was picked), so what happens next (the toss, the
                // drop, the roll, the throw, a foul pop-up dropping on past the glove) starts from here.
                // (A throw pick this phone showed that ended with the ball still in the hand, nobody to throw at,
                // has nothing to carry on: the ball was in the glove all along, so the drawn play goes on at the
                // play clock. It used to go back to the glove, and replay the second and more since, as the
                // settled play arrived.)
                playOpenedWithChance = false
                settleDelay = max(0, playTime(at: now) - anchor)
            } else if view.chance != nil, view.hit == nil, view.run.map({ $0.done == nil }) == true {
                // A live hit's fielder has the loose ball now: the play waits for the throw like a chance.
                playOpenedWithChance = true
            }
            // The first view to settle the chance this play opened with (the catch's throw choice, or the play):
            // when it came, on the play clock.
            if chanceCallAt == nil, view.throwChoice != nil || view.hit?.chance != nil || view.foul != nil {
                chanceCallAt = playTime(at: now)
            }
            acknowledgeMarks(view)
            // The pad comes up as the choice arrives: its guard (`throwAfterChoice`) is timed from here.
            if Baseball.openPick(view) == nil {
                throwChoiceAt = nil
            } else if throwChoiceAt == nil {
                throwChoiceAt = now
                // A pick opened again on the play (the throw on from the bag, `Baseball.openRelayPick`, or the ball
                // in hand again once a runner breaks): a fresh throw.
                myThrow = nil
                padTouches = []
            }
            // The host threw somewhere else (my pick reached it too late, or was turned away): it isn't my throw.
            if let mine = myThrow, Baseball.openPick(view) == nil, let hit = view.hit, hit.throwTo != mine.base,
               hit.relayTo != mine.base {
                myThrow = nil
            }
        }
        refreshDrawnRoute()
        defenseJobs.see(view, me: me)
        runDesk.receive(view)
        // Last, so a home run's card is timed on the play clock just set.
        moments.receive(view, at: now, playStart: playArrival)
    }

    // MARK: Big moments

    /// The now-batting, home run and inning cards (`SpoonBallMoments`), timed from when their views arrived here.
    public private(set) var moments = SpoonBallMoments()
    /// Moments whose VoiceOver line has been spoken (not observed: saying it doesn't change what is drawn).
    @ObservationIgnored private var announced: Set<String> = []

    /// The card showing now, if any.
    public func moment(at now: Double) -> SpoonBallMoments.Shown? { moments.shown(at: now) }

    /// Whether to speak moment `id`'s VoiceOver line now: true the first time it is asked for each moment, so a
    /// card is announced once however often it is drawn.
    public func shouldAnnounce(_ id: String) -> Bool { announced.insert(id).inserted }

    /// Am I batting / pitching / in the field right now?
    public var isBatting: Bool { view?.batter == me && view?.finished == false }
    public var isPitching: Bool { view?.pitcher == me && view?.finished == false }
    public var isFielding: Bool { view.map { !$0.finished && $0.isFielding(me) } ?? false }
    /// My job on defense this half when my side splits them ("You pitch", "You catch"; `Baseball.defenseRoles`).
    public var defenseRole: Baseball.DefenseRole? { view?.defenseRole(of: me) }
    /// My own defensive jobs so far, for the inning card's "Swap!" (`Baseball.DefenseJobMemory`).
    public private(set) var defenseJobs = Baseball.DefenseJobMemory()

    /// Seconds since the current pitch view arrived.
    public func pitchTime(at now: Double) -> Double { now - pitchArrival }
    public func playTime(at now: Double) -> Double { now - playArrival }
    /// The clock the settled play is drawn on: the play clock, held back after a fielding chance by however long
    /// the settled play took to arrive after the ball reached the glove (`settleDelay`), so the ball, the fielders
    /// and the runners carry on from the glove instead of jumping ahead to where they would be by now. It carries
    /// on at the play's own speed, then runs a little fast and eases back, catching the play clock up over
    /// `catchUpSeconds` (the lag closing along a smoothstep: never more than 1.5 × the delay over that above the
    /// play's speed, and no change of speed in a step), so the play still finishes (runners reach their bases)
    /// before the host moves on to the next pitch, and a ball off a glove never shoots away.
    public func motionTime(at now: Double) -> Double {
        let t = playTime(at: now)
        guard settleDelay > 0, let anchor = settledAnchor, t > anchor else { return t }
        let since = t - anchor - settleDelay
        guard since > 0 else { return anchor }
        let span = catchUpSeconds
        guard since < span else { return t }
        let u = since / span
        return t - settleDelay * (1 - u * u * (3 - 2 * u))
    }
    /// Seconds the held-back play takes to catch up (`motionTime`): at least `settleCatchUp`, and long enough that
    /// the drawn clock never runs more than `catchUpRate` times the play's speed, so a runner at full stride is
    /// never drawn faster than the scene's runners can follow (`Follower.runner`'s top over `runnerSpeed`) and
    /// doesn't fall behind where the rules have them; but done a beat before the play ends.
    public var catchUpSeconds: Double {
        let needed = 1.5 * settleDelay / (Self.catchUpRate - 1)
        guard needed > Self.settleCatchUp, let hit = view?.hit ?? missedBeforePickup, let anchor = settledAnchor else {
            return Self.settleCatchUp
        }
        let room = hit.duration - anchor - settleDelay - Baseball.trotSettle
        return max(Self.settleCatchUp, min(needed, room))
    }
    /// The fastest the held-back play's clock runs against the play clock while it catches up: what the scene's
    /// runners can follow at full stride (`Follower.runner`'s top over `Baseball.runnerSpeed`).
    public static var catchUpRate: Double { Follower.runner.top / Baseball.runnerSpeed }
    /// The moment a settled play carries on from on a phone that was showing it open: the throw leaving the hand
    /// after a throw choice, otherwise the ball reaching the glove (nil: the play never waited).
    public static func settleAnchor(_ hit: Baseball.HitRecord) -> Double? {
        guard let chance = hit.chance else { return nil }
        return hit.throwAt ?? chance.time
    }
    /// The moment the drawn play carries on from (`settleAnchor`): the view's, or once a live play's missed ball
    /// has been picked up (a view that no longer carries the miss, `missedBeforePickup`) the miss's, so the drawn
    /// clock goes on catching up rather than leaping to the play clock as the pick-up arrives.
    var settledAnchor: Double? {
        guard let view else { return nil }
        return Self.settleAnchor(view) ?? missedBeforePickup.flatMap { Self.settleAnchor($0) }
    }
    /// The moment the play in `view` carries on from (`settleAnchor` of its settled play; for a foul pop-up nobody
    /// caught, the ball reaching the glove spot), nil when it is not a settled chance.
    public static func settleAnchor(_ view: Baseball.PublicView) -> Double? {
        if let hit = view.hit { return settleAnchor(hit) }
        return view.foul?.time
    }
    /// Seconds over which a held-back play catches up with the play clock (see `motionTime`): 2, so a call that
    /// came as late as a chance waits for (its window and `Baseball.fieldGrace` after the glove, about 0.8 s) peaks
    /// at 1.6 × the play's speed; over 1 s it ran 1.8 × from a standstill, which read as the ball shooting off the
    /// glove.
    public static let settleCatchUp = 2.0
    /// Play-clock seconds this phone had drawn the open throw choice up to when the settled throw arrived late (0
    /// when it didn't wait): the runners and the covering fielders hold there while the held-back play catches
    /// up, instead of going back to where they were at the throw (`Baseball.runner`, `fielderPosition`).
    public var heldUntil: Double {
        guard settleDelay > 0, let hit = view?.hit, hit.throwTo != nil, let anchor = Self.settleAnchor(hit) else {
            return 0
        }
        return anchor + settleDelay
    }
    /// Play-clock seconds at which the host's play view arrived (0 when the play began on its arrival): until then
    /// the ball was drawn from this phone's own guess (my swing's preview, or the pitch reaching the spoon).
    public var playViewDelay: Double { max(0, playViewArrival - playArrival) }
    /// Where the current play began on the pitch clock (`pitchTime` = `playTime` + this).
    public var playStartOnPitchClock: Double { playArrival - pitchArrival }
    public func phaseTime(at now: Double) -> Double { now - phaseArrival }
    /// The pitcher's aim clock at `now` in a person's own seconds (left, and the whole of it): the phase's game
    /// seconds (`total`, `PublicView.phaseSeconds`) over the game's pace (`Baseball.clockRate`), so it counts down
    /// a real second a second whatever the pace.
    public func aimClock(total: Double, at now: Double) -> (left: Double, total: Double) {
        let rate = Baseball.clockRate(view)
        return (max(0, total - phaseTime(at: now)) / rate, total / rate)
    }

    // MARK: Batting

    /// Whether a swing now would count (a pitch I am facing, not yet swung at or taken).
    public var canSwing: Bool {
        guard isBatting, let view, view.phase == .pitch, let pitch = view.pitch else { return false }
        return pitch.number == pitchSeen && mySwing == nil && tookPitch != pitch.number
    }

    /// Where my spoon ring is on the zone (zone units, +y up; the middle by default), moved by the left thumb. It
    /// stays where I left it from pitch to pitch.
    public var batAim: Vec2 = .zero
    /// Toggle bunt is on (`toggleBunt`): the spoon held level in the zone, bunting by itself as the ball arrives
    /// (`takeIfPassed`), and the two swings greyed out. For the rest of the at-bat, or until toggled off.
    public private(set) var squared = false
    /// A swing disc a thumb is holding down that has not swung (before the pitch is on its way): the spoon on the
    /// zone shows its shape meanwhile (`shownSwing`). Nil when no thumb is on one.
    public private(set) var pressedSwing: Baseball.SwingKind?
    /// The aim phase (by pitch number, at an at-bat's first pitch) the bunt was last turned off for.
    @ObservationIgnored private var squareResetFor: Int?
    /// The aim phase (by pitch number) the spoon was last put back in the middle for.
    @ObservationIgnored private var aimResetFor: Int?

    /// Moves my spoon ring by a drag (`dx` right, `dy` down, points) that started with the ring at `start`, where
    /// `span` points of thumb travel cover the whole range across.
    public func moveAim(from start: Vec2, dx: Double, dy: Double, span: Double) {
        let scale = 2 * Baseball.batLimit / max(span, 1)
        batAim = Self.clampAim(Vec2(start.x + dx * scale, start.y - dy * scale))
    }

    /// Puts the spoon ring at `point` (clamped to where it can go).
    public func setAim(_ point: Vec2) {
        batAim = Self.clampAim(point)
    }

    /// The left thumb's aim stick while it is down (x right, y up, at most 1 long, `SpoonBallAimStick`); nil when
    /// no thumb is on it.
    public private(set) var aimStick: Vec2?
    /// When the spoon was last moved on under the stick.
    @ObservationIgnored private var aimStepAt: Double?

    /// The aim stick moved (or the thumb landed on it): the spoon follows on to now, then heads for the new spot.
    /// The first touch ends the teaching ghost and counts as using the aim (`aimTouching`).
    public func aimStickMoved(_ stick: Vec2, at now: Double) {
        if aimStick == nil {
            cancelGhost()
            aimTouching = true
        }
        stepAimStick(at: now)
        aimStick = stick.isFinite ? stick.clamped(length: 1) : .zero
    }

    /// The thumb left the aim stick: the spoon stays where it is (until the next pitch, which starts it in the
    /// middle again).
    public func aimStickReleased(at now: Double) {
        stepAimStick(at: now)
        aimStick = nil
        aimTouching = false
    }

    /// Moves the spoon on under the aim stick to `now`: toward the spot the stick points at
    /// (`SpoonBallAimStick.spot`: the stick's middle is the zone's middle, a full push its edge and a little
    /// more), with a light ease (`SpoonBallAimStick.follow`). Call often (every frame the scene draws, the view's
    /// 20 ms loop, and each time the thumb moves); with no thumb on the stick it changes nothing. Once I have swung at this pitch the spoon is
    /// frozen where I swung until the next one. `now` is the match clock; the ease runs in real seconds
    /// (`SpoonBallAimStick.realSeconds`), so the game's pace never slows a thumb.
    public func stepAimStick(at now: Double) {
        defer { aimStepAt = now }
        guard let last = aimStepAt, let stick = aimStick, mySwing == nil else { return }
        let next = SpoonBallAimStick.follow(aim: batAim, toward: SpoonBallAimStick.spot(for: stick),
                                            dt: SpoonBallAimStick.realSeconds(now - last, view: view))
        if next != batAim { batAim = next }
    }

    /// The spoon ring's spot for a touch at (`x`, `y`) points from the top-left of a square `side` across spanning
    /// the ring's whole range (`SpoonBallLayout.aimPoint`): absolute. (The old aim pad's mapping; the batting
    /// controls now use the aim stick, `aimStickMoved`.)
    public static func aimPoint(x: Double, y: Double, side: Double) -> Vec2 {
        SpoonBallLayout.aimPoint(x: x, y: y, side: side)
    }

    /// Whether a thumb is on the aim stick now (`aimStickMoved`; the debug demo sets it too).
    public var aimTouching = false {
        didSet {
            guard aimTouching, !oldValue else { return }
            // Count the pitches the stick was used on: the one being waited for, or the one on its way.
            let index = pitchesFaced - (view?.phase == .pitch ? 1 : 0)
            if padUsedOn != index {
                padUsedOn = index
                padPitches += 1
            }
        }
    }

    /// Pitches I have faced this match, and on how many of them I used the aim stick (`padPitches`, named for
    /// the aim pad it replaced).
    public private(set) var pitchesFaced = 0
    public private(set) var padPitches = 0
    private var padUsedOn: Int?

    /// Whether the "Push to aim" label is up: for my first three pitches of a match, or until I have used the
    /// stick on two of them.
    public var showsAimHint: Bool {
        guard isBatting, let view else { return false }
        let done = pitchesFaced - (view.phase == .pitch ? 1 : 0)
        return done < 3 && padPitches < 2
    }

    // MARK: The first-pitch teaching ghost

    /// When the ghost began (the first aim phase I bat in), and whether it is over (played out, cancelled by a
    /// touch, or the pitch was thrown).
    public private(set) var ghostStart: Double?
    public private(set) var ghostDone = false
    /// The aim easing back to the middle after a pitch cut the ghost short: where from and since when.
    private var ghostEase: (from: Vec2, at: Double)?

    /// Seconds into the teaching ghost (a fingertip over the pad, then a hold on the Swing disc), or nil when it
    /// is not playing.
    public func ghostTime(at now: Double) -> Double? {
        guard let start = ghostStart, !ghostDone, isBatting, view?.phase == .aim else { return nil }
        let t = now - start
        return t >= 0 && t < SpoonBallAimDemo.ghostSeconds ? t : nil
    }

    /// Whether the first-pitch ghost is playing now.
    public func showsFirstPitchGhost(at now: Double) -> Bool { ghostTime(at: now) != nil }

    /// Any touch ends the ghost at once; the ring stays where it is (under the thumb).
    public func cancelGhost() {
        ghostDone = true
        ghostEase = nil
    }

    /// Runs the ghost: while its fingertip slides it drives my real aim (so the pad's dot, the ring on the zone
    /// and the spoon all move together); if the pitch came first, the aim eases back to the middle. Call often
    /// (the view's 20 ms loop). Returns whether it moved the aim.
    @discardableResult
    public func stepGhost(at now: Double) -> Bool {
        if let ease = ghostEase {
            let u = (now - ease.at) / SpoonBallAimDemo.ghostEaseSeconds
            setAim(Vec2.lerp(ease.from, .zero, SpoonBallAimDemo.smooth(u)))
            if u >= 1 { ghostEase = nil }
            return true
        }
        guard let t = ghostTime(at: now) else {
            if let start = ghostStart, !ghostDone, now - start >= SpoonBallAimDemo.ghostSeconds { ghostDone = true }
            return false
        }
        guard let spot = SpoonBallAimDemo.ghostAim(at: t) else { return false }
        setAim(spot)
        return true
    }

    static func clampAim(_ p: Vec2) -> Vec2 {
        let limit = Baseball.batLimit
        return Vec2(min(max(p.x, -limit), limit), min(max(p.y, -limit), limit))
    }

    /// Whether a swing can be picked now: I am at bat with a pitch to come, or on its way and not yet swung at.
    public var canChooseSwing: Bool {
        guard isBatting, let view, !view.finished else { return false }
        return view.phase == .aim || canSwing
    }

    /// A tap on Toggle bunt: on squares round (the spoon on the zone turns to the bunt's wide, level spoon at once,
    /// it bunts by itself as the ball arrives if the ball's middle is on it, and Swing and Power grey out); off
    /// pulls the spoon back and the swings are live again. It stays as it is from pitch to pitch in the at-bat.
    public func toggleBunt() {
        guard canChooseSwing else { return }
        squared.toggle()
    }

    /// Squares round to bunt or pulls back, outright (the screenshot demo, and VoiceOver).
    public func square(_ on: Bool) {
        guard canChooseSwing else { return }
        squared = on
    }

    /// A thumb went down on (`kind`) or came off (nil) a swing disc: while it is down and has not swung, the spoon
    /// on the zone shows that swing's shape.
    public func pressSwing(_ kind: Baseball.SwingKind?) {
        if pressedSwing != kind { pressedSwing = kind }
    }

    /// The swing the spoon on the zone is drawn for: the one I swung, the bunt while squared, the disc a thumb is
    /// on, or Swing.
    public var shownSwing: Baseball.SwingKind {
        if let kind = mySwing?.kind { return kind }
        if isSquared { return .bunt }
        return pressedSwing ?? .swing
    }

    /// Whether I am squared round to bunt (the pitch still to come or on its way, not yet bunted).
    public var isSquared: Bool { squared && canChooseSwing && mySwing == nil }

    /// Toggle bunt is on for my at-bat (drawn on the toggle, between pitches too).
    public var buntOn: Bool { squared && isBatting }

    /// Whether Swing and Power take a tap now: a pitch to swing at, and Toggle bunt off.
    public var swingsLive: Bool { canSwing && !squared }

    /// A tap on the Swing disc: a normal swing now (one tap, timed by the moment the thumb went down). Returns
    /// the action to send (once per pitch), or nil when there is nothing to swing at.
    public func swing(at now: Double) -> Baseball.Action? {
        swing(kind: .swing, at: now)
    }

    /// Swings now with `kind`: the Swing disc (`.swing`) or the Power disc (`.power`), each timed by its own tap.
    /// Not while Toggle bunt is on (both are greyed out then: the bunt goes by itself). A bunt is not swung
    /// (`toggleBunt`): `.bunt` squares round instead and returns nil. Returns the action to send (once per pitch).
    /// `lead`: pitch-clock seconds added to the tap's moment before it is judged and sent (`Baseball.swingLead` for
    /// a person's touch; 0 in the tests that time a swing exactly). The swing carries the judged time, so the host
    /// judges it the same.
    public func swing(kind: Baseball.SwingKind, at now: Double, lead: Double = 0) -> Baseball.Action? {
        guard kind != .bunt else {
            square(true)
            return nil
        }
        guard canSwing, !squared, let pitch = view?.pitch else { return nil }
        return commit(Baseball.Swing(pitch: pitch.number, time: pitchTime(at: now) + lead, height: batAim.y,
                                     x: batAim.x, kind: kind, left: batsLeft), at: now)
    }

    /// Swings now as a phone from before the swing buttons did, by `power` alone (no kind): the sweeps that walk
    /// the old powers, and an older phone's swing in the tests.
    public func swing(power: Double, at now: Double) -> Baseball.Action? {
        guard canSwing, let pitch = view?.pitch else { return nil }
        return commit(Baseball.Swing(pitch: pitch.number, time: pitchTime(at: now), height: batAim.y,
                                     power: min(max(power, 0), 1), x: batAim.x, left: batsLeft), at: now)
    }

    /// Whether the batter at the plate bats left-handed (`PublicView.batsLeft`, the host's say): my swing carries
    /// it, so this phone judges it as the host will.
    var batsLeft: Bool { view?.batsLeft == true }

    /// Judges `swing` here (made at `now` on this phone), keeps it as mine and returns it to send.
    private func commit(_ swing: Baseball.Swing, at now: Double) -> Baseball.Action? {
        guard let pitch = view?.pitch else { return nil }
        mySwing = swing
        mySwingAt = now
        myContact = Baseball.contact(pitch: pitch, swing: swing, difficulty: level)
        myGuess = nil
        if let contact = myContact, let view, let preview = myPreview {
            if !preview.isFoul, preview.real {
                // Real flight: the play `flightPlay` makes of the preview (no spread, so no coin flips either),
                // and only when the host's spread can't make another play of it (`flightPlayHolds`); otherwise no
                // guess, and the camera holds the batting shot until the play arrives, as it does for a foul.
                guard Baseball.flightPlayHolds(contact, pitch: pitch, bases: view.bases, outs: view.outs,
                                               difficulty: level) else { return .swing(swing) }
                var rng = GameRNG(seed: 1)
                let play = Baseball.flightPlay(preview, bases: view.bases, outs: view.outs, difficulty: level, rng: &rng)
                myGuess = Guess(chance: play.contest?.chance, hit: play.contest == nil ? play.auto : nil)
            } else if !preview.isFoul {
                var rng = GameRNG(seed: 1)
                let auto = Baseball.fieldBall(preview, bases: view.bases, outs: view.outs, rng: &rng)
                if let contest = Baseball.fieldingChance(preview, auto: auto, bases: view.bases, outs: view.outs,
                                                         difficulty: level,
                                                         rng: &rng) {
                    myGuess = Guess(chance: contest.chance, hit: nil)
                } else {
                    myGuess = Guess(chance: nil, hit: auto)
                }
            }
        }
        return .swing(swing)
    }

    /// The report on my last swing (shown at once on my phone).
    public var myReport: Baseball.SwingReport? {
        guard let swing = mySwing, let pitch = view?.pitch, pitch.number == swing.pitch else { return nil }
        return Baseball.swingReport(pitch: pitch, swing: swing, difficulty: level)
    }

    /// Where my contact is sending the ball (before the host's small spread), for the instant flight off the spoon.
    /// With real flight (`realFlightEnabled`) it is the flight the host will fly, before its spread.
    public var myPreview: Baseball.BattedBall? {
        guard let contact = myContact, let pitch = view?.pitch else { return nil }
        return realFlightEnabled ? Baseball.flightPreview(contact, pitch: pitch, difficulty: level)
            : Baseball.ballPreview(contact, pitch: pitch, difficulty: level)
    }

    /// The match's level (`SpoonBallDifficulty`), from the latest view: the same numbers the host judges by.
    public var level: SpoonBallDifficulty { view?.level ?? .easy }

    /// The readout for my last swing (timing, how it came off the spoon, exit speed), at once on my phone; nil for
    /// a miss.
    public var myReadout: Baseball.ContactReadout? {
        guard let contact = myContact, let pitch = view?.pitch, pitch.number == mySwing?.pitch else { return nil }
        return Baseball.contactReadout(contact, pitch: pitch, difficulty: level)
    }

    /// Whether this phone's own hit leaves the spoon on real flight before the host's play arrives: the match's
    /// setting, from the host's view (`PublicView.realFlight`), never this phone's own build, so a phone on a build
    /// with real flight in a match without it (or the other way round) previews and guesses by the host's rules.
    public var realFlightEnabled: Bool { view?.realFlight == true }

    /// Once the pitch has gone by on this screen without a swing, tell the host (it would also time out).
    /// Squared to bunt, the moment the ball reaches the spoon: the bunt (`SwingKind.bunt`, timed at the plate,
    /// the spoon where it is now) when the ball's middle is in the level spoon's bowl; otherwise the spoon is
    /// pulled back and it is a take, there and then. Call often (the view's 20 ms loop).
    public func takeIfPassed(at now: Double) -> Baseball.Action? {
        guard canSwing, let pitch = view?.pitch else { return nil }
        let t = pitchTime(at: now)
        if squared, t >= pitch.plateTime {
            let bunt = Baseball.Swing(pitch: pitch.number, time: pitch.plateTime, height: batAim.y, x: batAim.x,
                                      kind: .bunt, left: batsLeft)
            if Baseball.contact(pitch: pitch, swing: bunt, difficulty: level) != nil {
                // The ball left the spoon at the plate, a moment before this check.
                return commit(bunt, at: now - max(0, t - pitch.plateTime))
            }
            tookPitch = pitch.number
            return .take(pitch.number)
        }
        guard t >= pitch.plateTime + 0.3 else { return nil }
        tookPitch = pitch.number
        return .take(pitch.number)
    }

    // MARK: Fielding

    /// Whether a catch tap now would count: a chance is open, I am fielding, it is mine to take (nobody runs it,
    /// or I do) and I haven't tried on this play.
    public var canField: Bool {
        guard isFielding, let view, view.phase == .play, let chance = view.chance, view.throwChoice == nil else {
            return false
        }
        if let by = chance.by, by != me { return false }
        return myCatch == nil
    }

    /// Tries for the open fielding chance now (the tap), judged here at once. Returns the action to send, or nil
    /// when there is nothing to try for, or it came so early (`Baseball.earlyTapGrace` before the window opens)
    /// that it is ignored: the try is kept for a tap in time. Only the first early tap is forgiven (tapping over
    /// and over still spends the try early), except for the player running the fielder, whose early touches only
    /// ever steer, and whose try in the last moment before the window waits for it (`tryOrWait`).
    public func field(at now: Double) -> Baseball.Action? {
        guard canField, let view, let chance = view.chance else { return nil }
        // A routine ball is caught by itself (`Baseball.catchesItself`): a tap could only spend the try early.
        if Baseball.catchesItself(chance, route: drawnRoute) { return nil }
        if Baseball.isTooEarlyToField(playTime(at: now), chance: chance) {
            if chaseIsMine { return nil }
            if earlyTapAt == nil {
                earlyTapAt = now
                return nil
            }
        }
        return chaseIsMine ? tryOrWait(at: now) : tryCatch(at: now)
    }

    /// The try itself, judged here with the run as this phone has it, at play-clock `time` (default: now).
    /// `dive`: on the stick, a dive that way (`Baseball.diveCatches`).
    func tryCatch(at now: Double, time: Double? = nil, dive: Vec2? = nil) -> Baseball.Action? {
        guard canField, let view, let chance = view.chance else { return nil }
        chaseHeld = false
        chaseTouch = nil
        waitingTry = nil
        stickScreen = nil
        // A mark still waiting for its slot never reaches the host now (the try settles the play there at once),
        // so it doesn't count here either.
        queuedMark = nil
        refreshDrawnRoute()
        let at = time ?? playTime(at: now)
        let route = drawnRoute
        myCatchWaited = time != nil
        myCatchEarly = nil
        var dive = dive
        if dive == nil, chaseIsMine, !Baseball.isTargetRoute(route), Baseball.stickHelps(chance),
           !Baseball.chaseReaches(route: route, chance: chance) {
            // Easy, on the stick: a Catch just out of reach dives at the ball, if a dive would get there.
            let toward = diveTowardBall(route: route, chance: chance, at: at)
            if Baseball.diveCatches(at: at, toward: toward, chance: chance, route: route) { dive = toward }
        }
        let attempt = Baseball.CatchAttempt(pitch: view.pitchNumber, time: at,
                                            dive: Baseball.isTargetRoute(route) ? nil : dive)
        myCatch = attempt
        myCatchAt = now
        myCatchChance = chance
        if let toward = attempt.diveToward {
            myCatchReached = Baseball.diveReaches(at: attempt.time, toward: toward, chance: chance, route: route)
            myCatchMade = Baseball.diveCatches(at: attempt.time, toward: toward, chance: chance, route: route)
            // Judged against the chance's window, early from the dive's own edge, late to `Baseball.catchLate`.
            myCatchWindow = chance.window
            myCatchEarly = Baseball.diveWindow(chance).early
            // The dive is drawn here at once, as the host will record it.
            myLayout = (view.pitchNumber, attempt.time, toward)
            return .field(attempt)
        }
        let laysOut = Baseball.laysOut(route: route, chance: chance)
        myCatchReached = laysOut || Baseball.chaseReaches(route: route, chance: chance)
        myCatchMade = Baseball.catches(at: attempt.time, chance: chance, route: route)
        myCatchWindow = Baseball.catchWindow(chance, route: route)
        // The dive is drawn here at once, as the host will record it.
        myLayout = laysOut ? (view.pitchNumber, Baseball.layoutMoment(attempt.time, chance: chance), nil) : nil
        return .field(attempt)
    }

    /// My try laid out (`Baseball.laysOut`, or a dive on the stick, `toward`): the pitch and the moment, drawn here
    /// until the host's view carries it.
    @ObservationIgnored private var myLayout: (pitch: Int, time: Double, toward: Vec2?)?

    /// `chance` as this phone draws it: with my own lay-out filled in before the host's view shows it, and a
    /// grounder being cut off ending where the drawn run scoops it or lets it through (`Baseball.cutSettle`), so the
    /// ball stops in the glove the moment it is reached, before the host's word arrives.
    public func drawnChance(_ chance: Baseball.FieldChance?) -> Baseball.FieldChance? {
        guard let chance else { return nil }
        if chance.cutUntil != nil { return Baseball.cutSettle(chance, route: drawnRoute) }
        guard chance.layout == nil, let mine = myLayout, mine.pitch == view?.pitchNumber else { return chance }
        var laid = chance
        laid.layout = mine.time
        laid.layoutX = mine.toward?.x
        laid.layoutY = mine.toward?.y
        return laid
    }

    /// "Dive!" shows instead of "Let go!" (or the tap's prompt): the window is open and my fielder is just out of
    /// reach, so the try now lays out for the ball (`Baseball.laysOut`).
    public func showsDive(at now: Double) -> Bool {
        if usesStick, !Baseball.isTargetRoute(drawnRoute) { return stickShowsDive(at: now) }
        guard steersChance, chaseWindowIsOpen(at: now), let chance = view?.chance else { return false }
        return Baseball.laysOut(route: drawnRoute, chance: chance)
    }

    /// The lay-out pose of fielder `index` at `now` (nil: not laid out), for the 3D view (`Baseball.layoutPose`).
    public func layoutPose(_ index: Int, hit: Baseball.HitRecord?, chance: Baseball.FieldChance?,
                           now: Double) -> (down: Double, toward: Vec2)? {
        guard let steered = drawnChance(chance) ?? hit?.chance, steered.fielder == index else { return nil }
        // After a miss they are up sooner, to chase the ball (`Baseball.diveUpAt`), as `fielderPosition` runs them.
        let pickup = hit.flatMap { $0.fielded == false && $0.fielder == index ? $0.fieldTime : nil }
        return Baseball.layoutPose(route: drawnRoute, chance: steered, pickup: pickup, at: motionTime(at: now))
    }

    /// Whether my last try was in time but the fielder wasn't there (the hint says to run to the shadow).
    public var missedTheSpot: Bool {
        guard myCatchMade == false, myCatchReached == false,
              let chance = view?.chance ?? view?.hit?.chance ?? view?.foul, let attempt = myCatch else { return false }
        return Baseball.inCatchWindow(attempt.time, chance: chance, route: drawnRoute)
    }

    // MARK: Running to the ball

    /// Whether this phone lets its player steer (`Baseball.chaseFielding`; tests switch it).
    public var steeringEnabled = Baseball.chaseFielding
    /// My thumb is down on the field steering the fielder.
    public private(set) var chaseHeld = false
    /// My steering marks the host hasn't shown back yet (drawn at once here, `drawnRoute`).
    public private(set) var pendingMarks: [Baseball.ChaseMark] = []
    /// Where my thumb is on the screen (points from the top-left of a `size` screen), aimed through the camera
    /// again every frame (`chaseTick`) so the fielder runs to the spot under it even while the shot glides.
    @ObservationIgnored public private(set) var chaseTouch: (point: SIMD2<Float>, size: SIMD2<Float>)?
    @ObservationIgnored private var chaseSeq = 0
    @ObservationIgnored private var lastSentAt: Double?
    @ObservationIgnored private var lastSentTarget: Vec2?
    /// A mark that came too soon after the last one (`sendMark`): its target (nil: a lift) and moment.
    @ObservationIgnored var queuedMark: (target: Vec2?, stick: Vec2?, time: Double)?
    /// Whether my last try had the fielder at the ball (nil before a try).
    public private(set) var myCatchReached: Bool?
    /// The live play's missed ball this phone last saw loose, once the view is its pick-up (the view's chance a
    /// pick-up by the fielder who ran it down, the ball still in their hand); nil otherwise.
    public var missedBeforePickup: Baseball.HitRecord? {
        guard let view, view.hit == nil, let pickup = view.chance, pickup.isPickup, let miss = looseMiss,
              miss.pitch == view.pitchNumber, miss.hit.fielder == pickup.fielder else { return nil }
        return miss.hit
    }

    /// The stick under my left thumb (`SpoonBallStick.vector`: x right, y up, at most 1 long; nil: no thumb on it).
    @ObservationIgnored public internal(set) var stickScreen: Vec2?
    /// The last stick sent to the host this play (field directions; nil: never pushed, the fielder runs by itself).
    @ObservationIgnored var lastSentStick: Vec2?
    /// The drawn correction on the steered fielder (blended out when the route changes under it).
    @ObservationIgnored private var chaseBlend = ChaseBlend()
    /// A live play's missed ball as last seen loose (`fielderSpot`): once a teammate picks it up the fielder who
    /// missed it is still drawn from it (backing the play up), and the one who picked it up too, until the pick-up.
    @ObservationIgnored private var looseMiss: (pitch: Int, hit: Baseball.HitRecord)?

    /// The open chance is mine to run (it may already be tried for).
    public var chaseIsMine: Bool {
        guard steeringEnabled, isFielding, let view, view.phase == .play, let chance = view.chance,
              view.throwChoice == nil else { return false }
        return chance.by == me
    }

    /// The steering layer is up: the chance is mine and not yet tried for.
    public var steersChance: Bool { chaseIsMine && myCatch == nil }

    /// Whether the catch band is open (from here a touch is the try, and steering is locked). It opens
    /// `Baseball.earlyTapGrace` before the window itself, and a try in that grace waits for the window
    /// (`tryOrWait`), so a lift a beat early still catches.
    public func chaseBandIsOpen(at now: Double) -> Bool {
        guard let chance = view?.chance else { return false }
        return playTime(at: now) >= Baseball.chaseBandOpens(chance)
    }

    /// Whether the catch window itself is open (play-clock `Baseball.chaseWindowOpens`): "Let go!" and the Catch
    /// disc wait for this, so doing what they say always catches (with the fielder there).
    public func chaseWindowIsOpen(at now: Double) -> Bool {
        guard let chance = view?.chance else { return false }
        return playTime(at: now) >= Baseball.chaseWindowOpens(chance, route: drawnRoute)
    }

    /// "Let go!" shows: my thumb is down and the window is open, so lifting it now is the catch.
    public func showsLetGo(at now: Double) -> Bool { steersChance && chaseHeld && chaseWindowIsOpen(at: now) }

    /// A try made in the grace just before the window (a lift or a touch a beat early), waiting to be made as the
    /// window opens (`Baseball.heldTryTime`, just inside it; play-clock seconds; `chaseTick` makes it).
    public private(set) var waitingTry: Double?

    /// The try for the ball once the band is open: now if the window is well open, otherwise it waits for it
    /// and is made just inside it (`Baseball.heldTryTime`), as if the thumb had lifted then (the host sees an
    /// ordinary try in time, never one on the window's edge).
    func tryOrWait(at now: Double) -> Baseball.Action? {
        guard canField, let chance = view?.chance else { return nil }
        let held = Baseball.heldTryTime(chance, route: drawnRoute)
        guard playTime(at: now) < held else { return tryCatch(at: now) }
        chaseHeld = false
        chaseTouch = nil
        waitingTry = held
        return nil
    }

    /// The teammate running the open chance's fielder, when it isn't me (this phone just watches).
    public var chaser: PlayerID? {
        guard isFielding, let view, view.phase == .play, let by = view.chance?.by ?? view.hit?.chance?.by,
              by != me else { return nil }
        return by
    }

    /// The route the fielder is drawn on here: the host's, plus my marks it hasn't shown back yet. Kept up to date
    /// as views arrive and marks go out (`refreshDrawnRoute`), so drawing nine fielders a frame builds nothing.
    /// On the stick a mark still waiting for its send slot is drawn at once too (it goes out with its own moment).
    @ObservationIgnored public private(set) var drawnRoute: [Baseball.ChaseMark] = []
    /// The route as the host will have it: `drawnRoute` without a stick mark still waiting for its slot.
    @ObservationIgnored private(set) var sentRoute: [Baseball.ChaseMark] = []

    func refreshDrawnRoute() {
        guard let view else {
            drawnRoute = []
            sentRoute = []
            return
        }
        if let hit = view.hit {
            drawnRoute = hit.route ?? []
            sentRoute = drawnRoute
            return
        }
        let host = view.route ?? []
        let acked = host.last?.seq ?? 0
        sentRoute = pendingMarks.contains { $0.seq > acked } ? host + pendingMarks.filter { $0.seq > acked } : host
        drawnRoute = sentRoute
        if let queued = queuedMark, let stick = queued.stick, view.chance != nil {
            drawnRoute.append(Baseball.ChaseMark(pitch: view.pitchNumber, seq: chaseSeq + 1,
                                                 time: max(queued.time, sentRoute.last?.time ?? 0), stick: stick))
        }
    }

    /// A thumb went down on the field over ground point `point` (field units; nil: not over the table). Before the
    /// band it starts steering (never spending the catch); inside it, a fresh touch is the catch.
    public func chaseDown(at point: Vec2?, now: Double) -> Baseball.Action? {
        guard steersChance, !chaseHeld, waitingTry == nil else { return nil }
        if chaseBandIsOpen(at: now) { return tryOrWait(at: now) }
        chaseHeld = true
        guard let point else { return nil }
        return sendMark(target: leashed(point, now: now), now: now, force: true)
    }

    /// The thumb moved (or the camera moved under it) to ground point `point`. Steers until the band opens, at
    /// most `chaseSendRate` times a second and only for a real move.
    public func chaseMove(to point: Vec2?, now: Double) -> Baseball.Action? {
        guard steersChance, chaseHeld, !chaseBandIsOpen(at: now), let point else { return nil }
        return sendMark(target: leashed(point, now: now), now: now, force: false)
    }

    /// The thumb lifted: inside the band that is the catch; before it, the fielder runs on by itself.
    public func chaseUp(now: Double) -> Baseball.Action? {
        guard chaseHeld else { return nil }
        chaseHeld = false
        chaseTouch = nil
        guard steersChance else { return nil }
        if chaseBandIsOpen(at: now) { return tryOrWait(at: now) }
        return sendMark(target: nil, now: now, force: true)
    }

    /// `chaseDown` for a screen touch at `point` on a `size` screen, aimed through the camera where it is now.
    public func chaseTouchDown(_ point: SIMD2<Float>, size: SIMD2<Float>, now: Double) -> Baseball.Action? {
        guard steersChance, !chaseHeld else { return nil }
        let action = chaseDown(at: groundPoint(point, size: size), now: now)
        if chaseHeld { chaseTouch = (point, size) }
        return action
    }

    /// `chaseMove` for the thumb sliding to screen point `point`.
    public func chaseTouchMoved(_ point: SIMD2<Float>, size: SIMD2<Float>, now: Double) -> Baseball.Action? {
        guard chaseHeld else { return nil }
        chaseTouch = (point, size)
        return chaseMove(to: groundPoint(point, size: size), now: now)
    }

    /// Every frame: a try waiting for the window is made once it opens; a still thumb under a gliding camera (or a
    /// fielder running up to the leash) aims again.
    public func chaseTick(now: Double) -> Baseball.Action? {
        if let queued = queuedMark {
            guard steersChance else {
                queuedMark = nil
                refreshDrawnRoute()
                return nil
            }
            guard slotIsFree(at: now) else { return nil }
            return emitMark(target: queued.target, stick: queued.stick, time: queued.time, now: now)
        }
        if let at = waitingTry {
            guard steersChance else {
                waitingTry = nil
                return nil
            }
            return playTime(at: now) >= at ? tryCatch(at: now, time: at) : nil
        }
        // A held stick under a gliding camera points another way on the field: send it again.
        if stickScreen != nil { return sendStick(now: now, force: false) }
        guard chaseHeld, let touch = chaseTouch else { return nil }
        return chaseMove(to: groundPoint(touch.point, size: touch.size), now: now)
    }

    /// The ground point under screen point `point` through this frame's camera (nil: none yet, or above the
    /// horizon).
    public func groundPoint(_ point: SIMD2<Float>, size: SIMD2<Float>) -> Vec2? {
        guard let shot = cameraShot else { return nil }
        return Self.groundPoint(point, size: size, shot: shot)
    }

    /// Where a ray through screen point `point` (points from the top-left of a `size` landscape screen) meets the
    /// cloth, in field units: the inverse of `SpoonBallFraming.Shot.project`.
    public static func groundPoint(_ point: SIMD2<Float>, size: SIMD2<Float>, shot: SpoonBallFraming.Shot) -> Vec2? {
        guard size.x > 0, size.y > 0 else { return nil }
        let forward = simd_normalize(shot.look - shot.eye)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        // Widened on an iPad's squarer screen like the drawn camera (`SpoonBallNarrowScreen`): the spot under the thumb.
        let t = tan(shot.fieldOfView / 2 * .pi / 180) * SpoonBallNarrowScreen.tangentScale(width: size.x, height: size.y,
                                                                                          widening: shot.widening)
        let u = point.x / size.x * 2 - 1
        let v = 1 - point.y / size.y * 2
        let ray = forward + right * (u * t * size.x / size.y) + up * (v * t)
        guard ray.y < -1e-4 else { return nil }
        let k = (SpoonBallFraming.placematTop - shot.eye.y) / ray.y
        let hit = shot.eye + ray * k
        return Vec2(Double(hit.x), Double(-hit.z))
    }

    /// The target kept on the table and within `Baseball.chaseLeash` of where my fielder is drawn now.
    private func leashed(_ point: Vec2, now: Double) -> Vec2 {
        let limit = Baseball.chaseFieldLimit
        let target = Vec2(min(max(point.x, -limit), limit), min(max(point.y, -limit), limit))
        guard let chance = view?.chance else { return target }
        let at = Baseball.steeredPosition(route: drawnRoute, fielder: chance.fielder, chance: chance,
                                          at: playTime(at: now))
        let d = target - at
        return d.length > Baseball.chaseLeash ? at + d * (Baseball.chaseLeash / d.length) : target
    }

    /// A steering mark for `target` (nil: a lift) as of now. Every mark, a touch-down or a lift included, keeps to
    /// `Baseball.chaseSendRate`: one that comes too soon waits (`queuedMark`, the latest replacing any waiting one)
    /// and `chaseTick` sends it, with its own moment, once the slot frees. A slide (`force` false) also has to
    /// move `Baseball.chaseSendDistance`.
    private func sendMark(target: Vec2?, now: Double, force: Bool) -> Baseball.Action? {
        guard let view, view.chance != nil else { return nil }
        if !force, let target, let last = queuedMark.map({ $0.target }) ?? lastSentTarget,
           (target - last).length < Baseball.chaseSendDistance {
            return nil
        }
        let time = playTime(at: now)
        guard slotIsFree(at: now) else {
            queuedMark = (target, nil, time)
            return nil
        }
        return emitMark(target: target, time: time, now: now)
    }

    func slotIsFree(at now: Double) -> Bool {
        lastSentAt.map { now - $0 >= 1 / Baseball.chaseSendRate - 1e-9 } ?? true
    }

    /// Sends a mark, unless the host's route is full (`Baseball.routeCap`): it would drop it, so it isn't drawn
    /// or sent here either, and this phone's run stays the host's.
    func emitMark(target: Vec2?, stick: Vec2? = nil, time: Double, now: Double) -> Baseball.Action? {
        queuedMark = nil
        let route = sentRoute
        guard let view, route.count < (stick == nil ? Baseball.routeCap : Baseball.stickRouteCap) else {
            refreshDrawnRoute()
            return nil
        }
        chaseSeq += 1
        // Never before the last mark, as the host keeps it.
        let mark = Baseball.ChaseMark(pitch: view.pitchNumber, seq: chaseSeq, time: max(time, route.last?.time ?? 0),
                                      target: target, stick: stick)
        pendingMarks.append(mark)
        refreshDrawnRoute()
        lastSentAt = now
        lastSentTarget = target
        if stick != nil { lastSentStick = mark.stick }
        return .chase(mark)
    }

    /// The host showed my marks back: they are in its route now (or the play is settled and carries its own).
    private func acknowledgeMarks(_ view: Baseball.PublicView) {
        if view.hit != nil || view.chance == nil {
            if !pendingMarks.isEmpty { pendingMarks = [] }
            return
        }
        // My next mark always comes after the host's last (it drops an older one).
        let acked = view.route?.last?.seq ?? 0
        chaseSeq = max(chaseSeq, acked)
        if pendingMarks.contains(where: { $0.seq <= acked }) { pendingMarks.removeAll { $0.seq <= acked } }
    }

    private func resetChase() {
        myLayout = nil
        waitingTry = nil
        queuedMark = nil
        chaseHeld = false
        chaseTouch = nil
        stickScreen = nil
        lastSentStick = nil
        pendingMarks = []
        chaseSeq = 0
        lastSentAt = nil
        lastSentTarget = nil
        chaseBlend = ChaseBlend()
    }

    /// Seconds a correction to my own steered fielder blends out over (my marks are drawn at once, so it is only
    /// the host's small adjustments), and to anyone else's (their marks reach this phone a little late).
    public static let ownCorrectionTime = 0.2
    public static let remoteCorrectionTime = 0.15

    /// Fielder `index` as this phone draws it during a play: `Baseball.fielderPosition` on the drawn route and the
    /// motion clock (`settleDelay`, `heldUntil` and the throw choice as ever), and for the chance's fielder any jump
    /// from a route that just changed under it blended out with a spring (`ownCorrectionTime` /
    /// `remoteCorrectionTime`). Call once per frame for each fielder.
    public func fielderSpot(_ index: Int, hit: Baseball.HitRecord?, chance: Baseball.FieldChance?,
                            choice: Baseball.ThrowChoice?, held: Double, now: Double) -> Vec2 {
        let time = motionTime(at: now)
        let route = drawnRoute
        let chance = drawnChance(chance)
        // A live play's bases are covered from contact (`Baseball.LiveCovers`), the same on every phone.
        let covers = view?.phase == .play ? view?.run?.covers : nil
        // Caught in a rundown: the two fielders on it close in from the play's own numbers (`Baseball.Rundown`).
        if covers != nil, let spot = Baseball.rundownFielderSpot(index, run: view?.run, at: playTime(at: now)) {
            return spot
        }
        if let raw = looseMissSpot(index, hit: hit, chance: chance, covers: covers, at: time) { return raw }
        let raw = Baseball.fielderPosition(index, hit: hit, chance: chance, choice: choice, held: held, route: route,
                                           covers: covers, at: time)
        guard let steered = chance ?? hit?.chance, steered.fielder == index else { return raw }
        let smooth = steered.by == me ? Self.ownCorrectionTime : Self.remoteCorrectionTime
        return raw + chaseBlend.offset(route: route, now: now, smoothTime: smooth) { old in
            Baseball.fielderPosition(index, hit: hit, chance: chance, choice: choice, held: held, route: old,
                                     covers: covers, at: time) - raw
        }
    }

    /// After a live play's loose ball is picked up (the view's chance is the pick-up, or the throw from it) the
    /// view no longer carries the miss: the fielder who missed it is drawn from the loose ball as this phone last
    /// saw it (backing up the play, `Baseball.fielderPosition`), not sent home, and the one who picked it up runs
    /// the same run into the pick-up on a phone drawing a moment behind it. Nil: the play's own drawing applies.
    private func looseMissSpot(_ index: Int, hit: Baseball.HitRecord?, chance: Baseball.FieldChance?,
                               covers: Baseball.LiveCovers?, at time: Double) -> Vec2? {
        guard let covers, let view else { return nil }
        if let hit, hit.chance != nil, hit.fielded == false, hit.throwTo == nil, chance == nil {
            looseMiss = (view.pitchNumber, hit)
            return nil
        }
        guard let miss = looseMiss, miss.pitch == view.pitchNumber, let missed = miss.hit.chance,
              let pickup = chance ?? hit?.chance, pickup.isPickup, pickup.fielder == miss.hit.fielder else { return nil }
        let mine = index == missed.fielder && index != miss.hit.fielder
        let running = index == miss.hit.fielder && time < pickup.time
        guard mine || running else { return nil }
        return Baseball.fielderPosition(index, hit: miss.hit, route: miss.hit.route, covers: covers, at: time)
    }

    // MARK: Throwing

    /// Whether a throw pick now would count: a throw choice is open, it is mine (I made the catch), I haven't
    /// picked yet and the window hasn't closed on this phone (`ThrowChoice.lastPick`: the host waits out my round
    /// trip after it closes, so a pick in time here always gets there in time).
    ///
    /// The throw pad takes only a fresh, deliberate touch: one that came down at least `throwAfterChoice` after the
    /// pad came up (`throwChoiceAt`), steering or not, so a kid still mashing the Catch disc (the pad sits where
    /// it was) never throws without choosing. `touchBegan` is when the touch came down on this phone's clock
    /// (default: now, a touch that comes down and counts at once). A kid who keeps mashing once the pad is up
    /// doesn't throw either: a touch counts only if no other touch came down on the pad in the `padTouchGap` before
    /// it (`notePadTouch`), so the throw waits for a pause and then a deliberate tap.
    /// `checkMash`: false for what the pad and the hint show (they stay steady while a thumb mashes); a touch's
    /// own throw always checks.
    public func canThrow(at now: Double, touchBegan: Double? = nil, checkMash: Bool = true) -> Bool {
        guard isFielding, let view, view.phase == .play, let choice = Baseball.openPick(view), choice.thrower == me else {
            return false
        }
        let began = touchBegan ?? now
        guard began <= now, let shown = throwChoiceAt, began - shown >= Self.throwAfterChoice else { return false }
        if checkMash, let before = padTouches.last(where: { $0 < began - Self.sameTouch }),
           began - before < Self.padTouchGap {
            return false
        }
        // A backstop only: the choice reaches this phone after my catch, so `throwAfterChoice` (longer) always
        // ends later. Kept so a base never takes the thumb that made a steered catch (a lift), whatever the timing.
        if steeringEnabled, let at = myCatchAt, began - at < Self.throwAfterCatch { return false }
        let time = playTime(at: now)
        // On a chased catch the choice reaches phones before it opens (`Baseball.throwOpens`): no pick while the
        // camera is still on the chase, so the bases are on screen before anyone can tap one.
        return myThrow == nil && time >= choice.opens && time <= choice.lastPick
    }

    /// Seconds after my catch before a base takes a touch (steering builds only, `steeringEnabled`). A backstop: it
    /// never decides anything today, since the pad's own guard (`throwAfterChoice`, from the choice's arrival, which
    /// is always after the catch) is longer.
    public static let throwAfterCatch = Baseball.steeredThrowDelay
    /// A pad touch counts only if no other touch came down on the pad this long before it: mashing throws nothing.
    public static let padTouchGap = 0.25
    /// Two reports of a touch-down closer than this are the same touch (the pad and the button both report it).
    static let sameTouch = 1e-6

    /// A touch came down on the throw pad at `time` (this phone's clock), on a button or not, live or not: the
    /// pad's mash check (`padTouchGap`) counts it. A touch reported twice counts once.
    public func notePadTouch(at time: Double) {
        guard throwChoiceAt != nil else { return }
        if padTouches.contains(where: { abs($0 - time) < Self.sameTouch }) { return }
        padTouches.append(time)
        padTouches.sort()
        if padTouches.count > 16 { padTouches.removeFirst(padTouches.count - 16) }
    }
    /// Seconds after the throw pad comes up (the choice reaches this phone) before a touch that comes down on it
    /// counts, steering or not: long enough that a tap meant for the Catch disc lands before it, short against the
    /// window (`Baseball.throwWindow`, 1.8 s).
    public static let throwAfterChoice = 0.3

    /// When a touch coming down now on the pad would first count (this phone's clock): the pad's guard after it came
    /// up, a `padTouchGap` after the last touch on it and, with steering, after my catch; nil before the choice has
    /// arrived.
    public var throwPadLive: Double? {
        guard let shown = throwChoiceAt else { return nil }
        var live = shown + Self.throwAfterChoice
        if let last = padTouches.last { live = max(live, last + Self.padTouchGap) }
        if steeringEnabled, let at = myCatchAt { live = max(live, at + Self.throwAfterCatch) }
        return live
    }

    /// Throws to `base` now: the action to send (once per play), or nil when it isn't mine to throw, the window
    /// has closed, there is no play at that base or the touch came down too soon (`canThrow`).
    /// `release`: the throw meter's needle as the thumb let go (`Baseball.throwMeter`; nil without it).
    /// `touchBegan`: when the touch came down (default: now). `late`: a meter hold that began too late to reach the
    /// green (`SpoonBallThrowMeter.reachesGreen`), judged slow but never wide.
    public func throwTo(base: Int, at now: Double, touchBegan: Double? = nil,
                        release: Double? = nil, late: Bool = false) -> Baseball.Action? {
        guard canThrow(at: now, touchBegan: touchBegan), let view, let choice = Baseball.openPick(view),
              takesThrow(base, choice: choice) else { return nil }
        let attempt = Baseball.ThrowAttempt(pitch: view.pitchNumber, base: base, time: playTime(at: now),
                                            release: release, late: release != nil && late ? true : nil)
        myThrow = attempt
        return .throwTo(attempt)
    }

    /// The bases lit as throw targets on this phone now: every live base while the pick is open (on every phone,
    /// so everyone sees the choice), only the one I picked once I have, none otherwise.
    public func throwTargets(at now: Double) -> [Int] {
        guard let view, view.phase == .play, let choice = Baseball.openPick(view) else { return [] }
        if let mine = myThrow { return [mine.base] }
        let time = playTime(at: now)
        guard time >= choice.opens, time <= choice.closes + choice.wait else { return [] }
        return choice.targets
    }

    /// Whether "Wait for it" shows after an ignored early tap.
    public func showsWaitForIt(at now: Double) -> Bool {
        guard canField, let at = earlyTapAt, let chance = view?.chance else { return false }
        // Never over the window itself: by then the right thing to do is tap.
        return now - at < 0.8 && playTime(at: now) < chance.time - chance.window
    }

    // MARK: Pitching

    /// The pitch type picked, the target placed on the zone (zone units) and when the wind-up hold began.
    public var pitchKind: Baseball.PitchKind = .swirl
    public var aimTarget: Vec2?
    public private(set) var windStart: Double?
    /// A pitch already went out for this aim (let go, boiled over, drawn or VoiceOver's Throw): nothing more can
    /// wind up or be thrown until the next aim, so a thumb still down after a boil-over can't send a second one.
    /// A pause clears it (`releaseHeldInputs`), since the host may never have had that pitch.
    public private(set) var pitchSent = false
    /// Whether the next pitch is on offer: false while the ball is on its way back to the pitcher and he gets set on
    /// the rubber after a play (`SpoonBallReturn`, which the scene steps), so the pitching controls come up, and a
    /// pitch can go, only once he holds the ball there. True when nothing draws a return (no scene).
    public var pitchOffered = true
    /// Counts the pauses that let go of what thumbs held (`releaseHeldInputs`), so a view can drop what only it
    /// holds (a stroke being drawn) when one comes.
    public private(set) var heldInputsReleased = 0
    /// The aim phase the pitching controls were set up for (they reset for each new pitch).
    private var aimKey: String?

    /// Clears the target and the gauge when a new aim phase starts. Call on every view change.
    public func resetAimIfNeeded() {
        guard let view, view.phase == .aim else {
            windStart = nil
            return
        }
        let key = "\(view.pitchNumber)-\(view.pitcher?.rawValue ?? "")"
        if key != aimKey {
            aimKey = key
            aimTarget = nil
            windStart = nil
            pitchSent = false
            pitchStick = nil
            pitchAimVelocity = .zero
        }
    }

    /// The pitcher's aim stick while a thumb is on it, in the zone's directions (x toward the zone's +x, y up, at
    /// most 1 long, already flipped for the mirrored camera by `pitchStickMoved`); nil when no thumb is on it.
    public private(set) var pitchStick: Vec2?
    /// How fast the target is moving under the stick (zone units a second), and when it was last moved on.
    @ObservationIgnored private var pitchAimVelocity: Vec2 = .zero
    @ObservationIgnored private var pitchStepAt: Double?

    /// Puts the target down the middle when this aim has none yet, so the target and the pitch's dotted preview
    /// show from the start and the stick moves it from there (both pitching modes). Only while I am aiming.
    public func startAiming() {
        guard isPitching, view?.phase == .aim, aimTarget == nil else { return }
        aimTarget = .zero
    }

    /// The pitching aim stick moved (or the thumb landed on it): the target moves on to now at the old push, then
    /// takes the new one (`SpoonBallAimStick`, the batting stick's feel, over the pitch's aim range). `stick` is the
    /// push as the screen shows it (x right, y up); `mirrored`: the pitcher's camera is behind the mound
    /// (`SpoonBallFraming.isMirrored`), where the screen's right is the zone's -x, so x is flipped and a push right
    /// still moves the target right on screen.
    public func pitchStickMoved(_ stick: Vec2, mirrored: Bool, at now: Double) {
        guard isPitching, view?.phase == .aim, !pitchSent else { return }
        startAiming()
        stepPitchAim(at: now)
        let push = stick.isFinite ? stick.clamped(length: 1) : .zero
        pitchStick = Vec2(mirrored ? -push.x : push.x, push.y)
    }

    /// The thumb left the pitching aim stick: the target stops where it is.
    public func pitchStickReleased(at now: Double) {
        stepPitchAim(at: now)
        pitchStick = nil
    }

    /// Moves the target on under the pitching aim stick to `now`, inside `Baseball.aimLimit`. Call often (every
    /// frame the scene draws, the view's 20 ms loop, and each time the thumb moves: each call moves it on only by
    /// the time since the last, so together they never go faster); with no thumb on the stick and the target at rest
    /// it changes nothing.
    public func stepPitchAim(at now: Double) {
        defer { pitchStepAt = now }
        guard let last = pitchStepAt, let target = aimTarget, pitchStick != nil || pitchAimVelocity != .zero else {
            return
        }
        let next = SpoonBallAimStick.step(aim: target, velocity: pitchAimVelocity, stick: pitchStick ?? .zero,
                                          dt: SpoonBallAimStick.realSeconds(now - last, view: view),
                                          limit: Baseball.aimLimit)
        pitchAimVelocity = next.velocity
        if next.aim != target { aimTarget = next.aim }
    }

    /// Moves the target by `step` (zone units, x as the screen shows it, flipped when `mirrored` as for the stick)
    /// at once: VoiceOver's nudges.
    public func nudgeTarget(_ step: Vec2, mirrored: Bool, at now: Double) {
        guard isPitching, view?.phase == .aim, !pitchSent else { return }
        placeTarget((aimTarget ?? .zero) + Vec2(mirrored ? -step.x : step.x, step.y), at: now)
    }

    /// The pitch for a drawn stroke (`SpoonBallDrawPitch`), at the target (down the middle if none was placed):
    /// nil for a tap or a stroke too short to count, while winding up, or when it isn't my pitch. `mirrored`: the
    /// pitcher's camera is behind the mound (`SpoonBallFraming.isMirrored`).
    public func throwDrawn(_ stroke: [SpoonBallDrawPitch.Sample], mirrored: Bool,
                           at now: Double) -> (action: Baseball.Action, score: SpoonBallDrawPitch.Score)? {
        guard isPitching, let view, view.phase == .aim, pitchOffered, windStart == nil, !pitchSent,
              let score = SpoonBallDrawPitch.score(stroke, kind: pitchKind, level: view.level,
                                                   clockRate: Baseball.clockRate(view)) else { return nil }
        let aim = SpoonBallDrawPitch.aim(kind: pitchKind, target: aimTarget ?? .zero, score: score, mirrored: mirrored)
        pitchStick = nil
        pitchAimVelocity = .zero
        pitchSent = true
        return (.pitch(aim), score)
    }

    /// VoiceOver's Throw: a Good release (between the gold and the blue's edge) at the target, or down the
    /// middle; nil when it isn't my pitch or one already went out.
    public func accessiblePitch() -> Baseball.Action? {
        guard isPitching, view?.phase == .aim, pitchOffered, !pitchSent else { return nil }
        let kind = pitchKind
        windStart = nil
        pitchStick = nil
        pitchAimVelocity = .zero
        pitchSent = true
        return .pitch(Self.aim(kind: kind, target: aimTarget ?? .zero,
                               release: kind.sweetSpot + (kind.perfectBand + kind.goodBand) / 2))
    }

    /// Places the target (clamped to where a pitch may be aimed). It may move while winding up.
    public func placeTarget(_ point: Vec2, at now: Double) {
        let limit = Baseball.aimLimit
        aimTarget = Vec2(min(max(point.x, -limit), limit), min(max(point.y, -limit), limit))
    }

    /// The pitcher pressed the wind-up (only once a target is placed, and not once this aim's pitch went out).
    public func beginWindUp(at now: Double) {
        guard isPitching, view?.phase == .aim, pitchOffered, aimTarget != nil, windStart == nil, !pitchSent else { return }
        windStart = now
    }

    /// The thumb went down on the zone pad: aim there and start winding up, in one go.
    public func pressAim(_ point: Vec2, at now: Double) {
        guard isPitching, view?.phase == .aim else { return }
        placeTarget(point, at: now)
        beginWindUp(at: now)
    }

    /// How long the wind-up has been held at `now`, in a person's own seconds: the match clock's seconds over the
    /// game's pace (`Baseball.clockRate`), so the gauge fills, and its gold comes round, in the same real time
    /// whatever the pace (a hold is a person's timing, like the aim clock, not part of the slowed play).
    public func heldSeconds(at now: Double) -> Double? {
        windStart.map { (now - $0) / Baseball.clockRate(view) }
    }

    /// The gauge's needle now (nil when not winding up).
    public func needle(at now: Double) -> Double? {
        heldSeconds(at: now).map { Baseball.gaugeNeedle(held: $0, kind: pitchKind) }
    }

    /// Let go of the wind-up: the pitch to send, or nil when not winding up or it isn't my pitch.
    public func throwPitch(at now: Double) -> Baseball.Action? {
        guard let held = heldSeconds(at: now) else { return nil }
        windStart = nil
        guard isPitching, view?.phase == .aim, !pitchSent, let target = aimTarget else { return nil }
        let release = Baseball.gaugeNeedle(held: held, kind: pitchKind)
        pitchSent = true
        return .pitch(Self.aim(kind: pitchKind, target: target, release: release))
    }

    /// Lets go of a wind-up without throwing (the pitching mode changed under the thumb): nothing is sent, it can't
    /// boil over, and a fresh press winds up anew. True when there was one.
    @discardableResult
    public func cancelWindUp() -> Bool {
        guard windStart != nil else { return false }
        windStart = nil
        return true
    }

    /// Held to the top of the gauge: it boils over and throws by itself (a wild one).
    public func throwIfBoiledOver(at now: Double) -> Baseball.Action? {
        guard let held = heldSeconds(at: now), held >= SpoonBallHoldPitch.boilsOverAfter(pitchKind) else {
            return nil
        }
        return throwPitch(at: now)
    }

    /// The aim to send for letting go at `release` (shared with the computer pitcher).
    public static func aim(kind: Baseball.PitchKind, target: Vec2, release: Double) -> Baseball.Aim {
        let r = Baseball.round(min(max(release, 0), 1), 3)
        return Baseball.Aim(kind: kind, x: Baseball.round(target.x, 2), y: Baseball.round(target.y, 2),
                            accuracy: Baseball.round(Baseball.pitchExecution(release: r, kind: kind), 3), release: r)
    }
}

/// The jump a steered fielder makes when its route changes under it (my unacknowledged marks replaced by the
/// host's, or someone else's mark arriving late), kept as an offset that a critically damped spring blends out, as
/// `CarPredictor` does with its corrections.
struct ChaseBlend {
    private var route: [Baseball.ChaseMark]?
    private var offset: Vec2 = .zero
    private var velocity: Vec2 = .zero
    private var last: Double?

    /// The offset to draw now. `jump(old)` is the fielder drawn on the old route minus the new drawing.
    mutating func offset(route new: [Baseball.ChaseMark], now: Double, smoothTime: Double,
                         jump: ([Baseball.ChaseMark]) -> Vec2) -> Vec2 {
        if let old = route, old != new {
            let d = jump(old)
            // A jump this big is not a correction worth drawing (a new play): start clean.
            if d.length < 30 {
                offset = offset + d
            } else {
                offset = .zero
                velocity = .zero
            }
        }
        route = new
        if let last, now > last {
            offset = SmoothFollow.smoothDamp(current: offset, target: .zero, velocity: &velocity,
                                             smoothTime: smoothTime, dt: now - last)
        }
        last = now
        return offset
    }
}

// MARK: Pauses

// Local times need no shifting across a pause: the view's clock is the match's game time
// (`SystemClock(timeline:)`), which stands still while paused.

extension BaseballClient {
    /// The match paused (someone's phone dropped, or the host's app went away) at game time `now` (which stands
    /// still until play resumes): whatever a thumb was holding is let go, with nothing sent meanwhile, since the
    /// host takes no input. A loaded swing and a wind-up are dropped. A fielder being steered gets its lift as of
    /// the pause, queued and sent by `chaseTick` once play resumes (the view's loop doesn't call it while paused),
    /// so the host stops steering to the last target and the fielder runs on by itself. Inside the catch band a
    /// lift would be a try, so there nothing is queued. Touches are ignored until play resumes (the controls check
    /// `SystemClock.isPaused`), so nothing is swung, thrown or caught on this screen that never counts.
    ///
    /// An action already on its way when the pause began may still reach the host before it holds; that is
    /// inherent and left alone.
    ///
    /// This aim's pitch counts as not sent again (`pitchSent`): a pitch let go just as the pause began may never
    /// have reached the host (it takes no input while paused), and play resumes in the same aim. One that did reach
    /// it moves it on to `.pitch`, so this phone's controls stand down, and the host refuses a second
    /// (`validatePitch` wants `.aim`).
    public func releaseHeldInputs(at now: Double) {
        heldInputsReleased += 1
        pitchSent = false
        windStart = nil
        // The pitching aim stick lets go too: the target stays where it is.
        pitchStick = nil
        pitchAimVelocity = .zero
        // The aim stick lets go where it is, at once (nothing moves while paused).
        aimStick = nil
        aimTouching = false
        pressedSwing = nil
        if chaseHeld, steersChance, view?.chance != nil, !chaseBandIsOpen(at: now) {
            queuedMark = (target: nil, stick: nil, time: playTime(at: now))
        }
        chaseHeld = false
        chaseTouch = nil
        // A stick being pushed is let go as of the pause (sent once play resumes).
        if stickScreen != nil {
            stickScreen = nil
            if steersChance, let chance = view?.chance, playTime(at: now) < Baseball.steerUntil(chance),
               let last = queuedMark?.stick ?? lastSentStick, last.length > 0 {
                queuedMark = (target: nil, stick: .zero, time: playTime(at: now))
                refreshDrawnRoute()
            }
        }
    }
}
