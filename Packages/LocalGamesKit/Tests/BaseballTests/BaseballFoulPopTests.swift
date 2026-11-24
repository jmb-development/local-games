import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Foul pop-ups under real flight (`Baseball.flightFoulPlay`): a foul ball in the air that a fielder can get under
/// before it comes down is a chance to catch it, offered like a fair fly's; caught, the batter is out; missed, or
/// out of everyone's reach, it is a foul ball, and a foul ball is never the third strike.
final class BaseballFoulPopTests: XCTestCase {
    typealias B = Baseball

    /// One pitch and one swing in a fresh real-flight match (two a side) for each seed (the batter already on
    /// `strikes`, with `outs` and runners on `bases`), the spoon under the ball and the timing anywhere in the
    /// window, so that weak contact pops balls up and early or late contact sends them down the lines. Returns the
    /// first whose ball (the one the host flies, worked out from the host's RNG as it stood before the swing) is
    /// foul, in the air and passes `want`, with the match right after the swing. A foul tip (contact under
    /// `foulTipQuality`) never passes: the spoon only ticked it.
    ///
    /// `drops`: a foul pop-up that comes down untaken. Since routine balls catch themselves (`Baseball.catchesItself`,
    /// `autoCatch`: a fielder under the ball takes it with no press), the fielder's runner steers them the wrong way
    /// right after the swing (unless it is one only a dive could get, or one they misplay, `routineMisplays`).
    static func foulInTheAir(strikes: Int = 0, outs: Int = 0, bases: Int = 0, seeds: ClosedRange<UInt64> = 1...6000,
                             drops: Bool = false,
                             _ want: (B.BattedBall) -> Bool) throws -> (state: B.State, ball: B.BattedBall)? {
        let players = [PlayerInfo].sample(4)
        for seed in seeds {
            var rng = GameRNG(seed: seed &* 31 &+ 7)
            var state = B.initialState(players: players, seed: seed, chase: true, flight: true)
            state.strikes = strikes
            state.outs = outs
            state.bases = bases
            guard let pitcher = state.pitcher, let batter = state.batter else { continue }
            let y = Double.random(in: -0.8...0.8, using: &rng)
            _ = try B.reduce(&state, .action(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), from: pitcher))
            guard let pitch = state.pitch else { continue }
            let late = Double.random(in: -0.15...0.15, using: &rng)
            while B.phaseElapsed(state) < pitch.plateTime + max(late, 0) + 0.02 - 1e-9 {
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
            }
            let swing = B.Swing(pitch: pitch.number, time: pitch.plateTime + late,
                                height: pitch.y - Double.random(in: 0...0.35, using: &rng),
                                power: Double.random(in: 0.2...1, using: &rng), x: pitch.x)
            guard let contact = B.contact(pitch: pitch, swing: swing, difficulty: state.difficulty) else { continue }
            var host = state.rng
            let ball = B.flightBattedBall(contact, pitch: pitch, difficulty: state.difficulty, rng: &host)
            guard ball.isFoul, contact.quality >= B.foulTipQuality, ball.launch > B.flightLaunch(B.airborneLaunch),
                  want(ball) else { continue }
            var after = state
            _ = try B.reduce(&after, .action(.swing(swing), from: batter))
            if drops, let chance = after.chance, B.catchesItself(chance, route: after.route),
               !B.routineMisplays(chance, pitch: after.pitchNumber) {
                // The fielder's runner steers them the wrong way (a thumb in the wrong place), so they never get
                // under it.
                guard let by = chance.by else { continue }
                let home = B.fielderHomes[chance.fielder]
                let away = home + (home - chance.point).normalized * 11
                _ = try B.reduce(&after, .action(.chase(B.ChaseMark(pitch: after.pitchNumber, seq: 1,
                                                                    time: B.phaseElapsed(after), target: away)),
                                                 from: by))
                guard let open = after.chance, !B.catchesItself(open, route: after.route) else { continue }
            }
            return (after, ball)
        }
        return nil
    }

    static func reachable(_ ball: B.BattedBall) -> Bool {
        B.flightFoulPlay(ball, quality: 1, bases: 0, outs: 0, difficulty: .easy) != nil
    }

    /// Ticks until the play is over and the next pitch is up.
    static func playOut(_ state: inout B.State) throws {
        var steps = 0
        while state.phase == .play, steps < 900 {
            _ = try B.reduce(&state, .tick(elapsed: B.dt))
            steps += 1
        }
    }

    /// A foul pop-up a fielder can get under is offered as a chance, marked foul, on its own flight, to the player
    /// running the fielding side, and the tap in time catches it: the batter is out (a pop-up, fly or liner, by
    /// the launch), nobody runs, and the next batter steps in.
    func testAReachableFoulPopIsOfferedAndCaught() throws {
        let found = try XCTUnwrap(Self.foulInTheAir { Self.reachable($0) }, "a reachable foul pop-up")
        var state = found.state
        let launch = B.BallLaunch(speed: found.ball.speed, launch: found.ball.launch, spray: found.ball.spray)
        let chance = try XCTUnwrap(state.chance, "offered as a chance")
        XCTAssertEqual(chance.foul, true)
        XCTAssertEqual(chance.flight, launch, "on the flight the host flew")
        XCTAssertTrue(B.ballFlight(launch).isFoul)
        XCTAssertLessThan(chance.time, B.ballFlight(launch).firstContact, "caught before it comes down")
        XCTAssertNil(state.hit)
        XCTAssertEqual(state.strikes, 0, "no strike while it is in the air")
        XCTAssertEqual(B.publicView(state).chance?.foul, true, "every phone sees it is a foul pop-up")
        let batter = state.batter, outs = state.outs
        let fielder = try XCTUnwrap(chance.by)
        while B.phaseElapsed(state) < chance.time - 1e-9 { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
        _ = try B.reduce(&state, .action(.field(B.CatchAttempt(pitch: state.pitchNumber, time: chance.time)),
                                         from: fielder))
        // With base running the catch is live a beat (time to tag up), then on the board.
        try Self.untilSettled(&state)
        let hit = try XCTUnwrap(state.hit, "caught")
        XCTAssertEqual(hit.fielded, true)
        XCTAssertEqual(hit.chance?.foul, true)
        XCTAssertTrue([.popOut, .flyOut, .lineOut].contains(hit.kind), "\(hit.kind)")
        XCTAssertEqual(hit.outs, 1)
        XCTAssertEqual(hit.runs, 0)
        XCTAssertEqual(state.outs, outs + 1)
        XCTAssertEqual(state.bases, 0, "nobody runs")
        XCTAssertNil(B.publicView(state).foul)
        try Self.playOut(&state)
        XCTAssertNotEqual(state.batter, batter, "the next batter is up")
        XCTAssertEqual(state.strikes, 0)
    }

    /// A foul ball in the air that nobody can get to is a foul ball, as ever: no chance, a strike.
    func testAnUnreachableFoulStaysAFoul() throws {
        let found = try XCTUnwrap(Self.foulInTheAir { !Self.reachable($0) }, "an unreachable foul in the air")
        var state = found.state
        XCTAssertNil(state.chance)
        XCTAssertNil(state.hit)
        XCTAssertEqual(state.call, .foul)
        XCTAssertEqual(state.strikes, 1)
        XCTAssertNil(B.publicView(state).foul, "nothing for the phones to follow")
        let batter = state.batter
        try Self.playOut(&state)
        XCTAssertEqual(state.batter, batter, "the at-bat goes on")
        XCTAssertEqual(state.outs, 0)
    }

    /// With two strikes, a foul pop-up nobody catches is a foul ball, not the third strike: the count stays, the
    /// batter stays, and every phone follows the ball on past the glove until the next pitch. A plain foul with
    /// two strikes is the same.
    func testATwoStrikeFoulIsNotAStrikeout() throws {
        let found = try XCTUnwrap(Self.foulInTheAir(strikes: 2, drops: true) { Self.reachable($0) },
                                  "a two-strike foul pop-up nobody gets")
        var state = found.state
        let chance = try XCTUnwrap(state.chance)
        XCTAssertEqual(chance.foul, true)
        let batter = state.batter
        // Nobody tries: the window closes and the ball drops.
        var steps = 0
        while state.chance != nil, steps < 900 {
            _ = try B.reduce(&state, .tick(elapsed: B.dt))
            steps += 1
        }
        XCTAssertEqual(state.phase, .play)
        XCTAssertEqual(state.call, .foul)
        XCTAssertEqual(state.strikes, 2, "never the third strike")
        XCTAssertEqual(state.outs, 0)
        XCTAssertNil(state.hit)
        XCTAssertFalse(state.atBatOver)
        XCTAssertEqual(B.publicView(state).foul, chance, "the phones follow the ball past the glove")
        XCTAssertEqual(B.publicView(state).call, .foul)
        try Self.playOut(&state)
        XCTAssertEqual(state.batter, batter, "the at-bat goes on")
        XCTAssertEqual(state.strikes, 2)
        XCTAssertNil(B.publicView(state).foul, "gone with the next pitch")

        var plain = try XCTUnwrap(Self.foulInTheAir(strikes: 2) { !Self.reachable($0) }, "a two-strike foul").state
        XCTAssertEqual(plain.call, .foul)
        XCTAssertEqual(plain.strikes, 2)
        try Self.playOut(&plain)
        XCTAssertEqual(plain.outs, 0)
        XCTAssertEqual(plain.strikes, 2)
    }

    /// A caught foul makes the out a fair ball caught there would (`caughtKind`, shared with `flightPlay`): a
    /// pop-up, a fly or a liner by its launch, a liner run down deep counting as a fly, so a runner on third tags up
    /// and scores on a deep one with fewer than two outs (never with two, never on a shallow one). Its record is
    /// rounded as a fair ball's is: where to a tenth, when to a hundredth. (On this field the only foul balls a
    /// fielder gets under past `tagUpDepth` are towering ones, pop-ups by their launch, which nobody tags on, fair
    /// or foul; liners and flies down the lines drop in front of the corner outfielders. So the tag-up is checked
    /// on the rule itself above.)
    func testACaughtFoulIsTheOutAFairCatchThereWouldBe() throws {
        // The rule itself: a liner is a fly once it is run down past the tag-up depth, whatever side of the line.
        XCTAssertEqual(B.caughtKind(launch: 12, at: B.polar(B.tagUpDepth - 1, 50)), .lineOut)
        XCTAssertEqual(B.caughtKind(launch: 12, at: B.polar(B.tagUpDepth + 1, 50)), .flyOut)
        XCTAssertEqual(B.caughtKind(launch: 12, at: B.polar(B.tagUpDepth + 1, 0)), .flyOut)
        XCTAssertEqual(B.caughtKind(launch: 30, at: B.polar(20, -50)), .flyOut)
        XCTAssertEqual(B.caughtKind(launch: 60, at: B.polar(80, -50)), .popOut)
        var rng = GameRNG(seed: 4242)
        var shallow = 0, caught = 0, deepest = 0.0
        for _ in 0..<20000 {
            let side: Double = Bool.random(using: &rng) ? 1 : -1
            var ball = B.BattedBall(speed: Double.random(in: 25...115, using: &rng),
                                    launch: Double.random(in: 7...70, using: &rng),
                                    spray: side * Double.random(in: 45.2...60, using: &rng), isFoul: true)
            ball.real = true
            guard let play = B.flightFoulPlay(ball, quality: 1, bases: 0b100, outs: 0, difficulty: .easy) else {
                continue
            }
            caught += 1
            let record = play.fielded, chance = play.chance
            let kind = B.caughtKind(launch: ball.launch, at: chance.point)
            XCTAssertEqual(record.kind, kind, "\(ball)")
            let window = kind == .popOut ? B.popUpWindow : kind == .flyOut ? B.flyWindow : B.lineDriveWindow
            XCTAssertEqual(chance.window, window * SpoonBallDifficulty.easy.tuning.catchWindow, "\(ball)")
            XCTAssertEqual(record.fieldX, B.round(chance.point.x, 1))
            XCTAssertEqual(record.fieldY, B.round(chance.point.y, 1))
            XCTAssertEqual(record.fieldTime, B.round(chance.time, 2))
            let deep = kind == .flyOut && chance.point.length > B.tagUpDepth
            XCTAssertEqual(record.runs, deep ? 1 : 0, "\(ball): a tag-up only on a deep fly")
            XCTAssertEqual(record.outs, 1)
            if !deep { shallow += 1 }
            deepest = max(deepest, chance.point.length)
            let two = try XCTUnwrap(B.flightFoulPlay(ball, quality: 1, bases: 0b100, outs: 2, difficulty: .easy))
            XCTAssertEqual(two.fielded.runs, 0, "\(ball): never with two out")
        }
        print("Spoon Ball: deepest foul catch \(deepest) (tag-up depth \(B.tagUpDepth))")
        XCTAssertGreaterThan(shallow, 5)
        XCTAssertGreaterThan(caught, 100)
    }

    /// Over thousands of swings, a foul ball is a chance exactly when some fielder can get to it in the air, as
    /// worked out here from the fielding rules (`BaseballFlightTests.room`; in foul ground anyone may run for it,
    /// the catcher still only near the plate): no chance nobody could reach, no ball someone could reach let drop
    /// without one. The chance is the first moment on the grid anyone can, the fielder one who can, the ball low
    /// enough to glove. A foul tip (however its flight would go), or a foul on the ground, is never a chance.
    func testAFoulIsAChanceExactlyWhenAFielderCanReachIt() throws {
        var rng = GameRNG(seed: 808)
        var reached = 0, dropped = 0
        for _ in 0..<12000 {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .simmer, x: 0, y: y, aimX: 0, aimY: y)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + Double.random(in: -0.15...0.15, using: &rng),
                                height: y + Double.random(in: -0.4...0.2, using: &rng),
                                power: Double.random(in: 0.15...1, using: &rng),
                                x: Double.random(in: -0.15...0.15, using: &rng))
            guard let c = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.flightBattedBall(c, pitch: pitch, difficulty: .easy, rng: &rng)
            guard ball.isFoul else { continue }
            let launch = B.BallLaunch(speed: ball.speed, launch: ball.launch, spray: ball.spray)
            let flight = B.ballFlight(launch)
            let play = B.flightFoulPlay(ball, quality: c.quality, bases: 0, outs: 0, difficulty: .easy)
            guard c.quality >= B.foulTipQuality, flight.isFoul, ball.launch > B.flightLaunch(B.airborneLaunch) else {
                XCTAssertNil(play, "\(launch): a foul tip or a foul on the ground")
                continue
            }
            // Popped straight back off the bowl's edge into the net behind the plate (the Nov 23 foul rules,
            // `Baseball.edgeFoul`, `foulIntoNet`): nobody plays it.
            guard abs(launch.spray) < B.foulIntoNet else {
                XCTAssertNil(play, "\(launch): into the net")
                continue
            }
            var first: Double?
            var k = Int((B.airReady * 100 - B.gridSlack).rounded(.up))
            while first == nil, Double(k) / 100 < flight.firstContact, Double(k) / 100 <= flight.end.time {
                let t = Double(k) / 100
                let q = flight.position(at: t)
                let spot = Vec2(q.x, q.y)
                if q.z <= B.catchHeight, spot.length < B.fenceDistance {
                    for i in B.fielderHomes.indices where i != 1 || spot.length < 12 {
                        if BaseballFlightTests.room(i, ball: spot, at: t) >= 0 { first = t }
                    }
                }
                k += 1
            }
            guard let at = first else {
                XCTAssertNil(play, "\(launch): out of everyone's reach")
                dropped += 1
                continue
            }
            let chance = try XCTUnwrap(play?.chance, "\(launch): a fielder can get there at \(at)")
            reached += 1
            XCTAssertEqual(chance.time, at, accuracy: 1e-9, "the first moment anyone can")
            XCTAssertEqual(chance.foul, true)
            XCTAssertEqual(chance.flight, launch)
            let q = flight.position(at: chance.time)
            XCTAssertLessThanOrEqual((Vec2(q.x, q.y) - chance.point).length, 0.071, "the glove spot is on the flight")
            XCTAssertLessThanOrEqual(q.z, B.catchHeight + 1e-9)
            XCTAssertGreaterThanOrEqual(BaseballFlightTests.room(chance.fielder, ball: chance.point, at: chance.time),
                                        -0.071)
            XCTAssertTrue(chance.fielder != 1 || chance.point.length < 12)
            XCTAssertEqual(play?.fielded.outs, 1)
        }
        XCTAssertGreaterThan(reached, 20)
        XCTAssertGreaterThan(dropped, 20)
    }

    // MARK: Drawn

    /// The ball a phone draws during a foul pop-up's play, as the 3D scene picks it (`ballMode`): the open chance
    /// on the play clock (`openChanceBall`), then the missed foul on the drawn play's clock (`missedFoulBall` at
    /// `motionTime`). nil outside it.
    static func drawnFoulBall(_ phone: BaseballClient, at now: Double) -> (position: Vec2, height: Double)? {
        guard let view = phone.view, view.phase == .play, view.hit == nil else { return nil }
        if let chance = view.chance {
            return B.openChanceBall(chance, choice: view.throwChoice, at: phone.playTime(at: now))
        }
        if let foul = view.foul { return B.missedFoulBall(foul, at: phone.motionTime(at: now)) }
        return nil
    }

    /// One phone watching a foul pop-up's play that nobody taps, every host view reaching it `lag` after the host
    /// sent it (the play begins at the swing): the ball it draws and the shot it frames, frame by frame at 60 a
    /// second, and the frame the miss arrived (its index).
    typealias Frame = (now: Double, ball: (position: Vec2, height: Double), shot: SpoonBallFraming.ShotKind)
    static func watchAMissedFoulPop(lag: Double) throws -> (chance: B.FieldChance, frames: [Frame], arrival: Int?) {
        let found = try XCTUnwrap(foulInTheAir(drops: true) { reachable($0) }, "a reachable foul pop-up that drops")
        var state = found.state
        let chance = try XCTUnwrap(state.chance)
        let phone = BaseballClient(me: try XCTUnwrap(state.pitcher))
        var queue: [(at: Double, view: B.PublicView)] = [(lag, B.publicView(state))]
        var hostTime = 0.0, now = 0.0
        var frames: [Frame] = []
        var arrival: Int?
        while now < 10 {
            while hostTime < now + 1, state.phase == .play {
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
                hostTime += B.dt
                queue.append((hostTime + lag, B.publicView(state)))
            }
            let open = phone.view?.chance != nil
            while let first = queue.first, first.at <= now + 1e-9 {
                phone.receive(first.view, at: now)
                queue.removeFirst()
            }
            if let ball = drawnFoulBall(phone, at: now) {
                if open, phone.view?.foul != nil { arrival = frames.count }
                frames.append((now, ball, SpoonBallFraming.shotKind(for: phone, at: now)))
            } else if !frames.isEmpty {
                break
            }
            now += 1.0 / 60
        }
        return (chance, frames, arrival)
    }

    /// Nobody taps (the usual case with young fielders): the miss reaches a phone well after the ball got to the
    /// glove spot (the window, the grace and the link). The drawn ball stays where it was held at the glove when
    /// the miss arrives, then goes on along its flight from there, catching the play up smoothly, as a fair ball
    /// dropped does, never leaping along the flight to where it is by then. The play's clock carries on through
    /// the call going from in play to foul.
    func testAMissedFoulPopCarriesOnFromTheGlove() throws {
        for lag in [0.05, 0.45] {
            let watched = try Self.watchAMissedFoulPop(lag: lag)
            let chance = watched.chance, frames = watched.frames
            let k = try XCTUnwrap(watched.arrival, "lag \(lag): the miss arrived while the play was drawn")
            XCTAssertGreaterThan(frames[k].now - lag, chance.time + chance.window, "lag \(lag): the miss came late")
            let before = frames[k - 1].ball, at = frames[k].ball
            XCTAssertEqual(before.position, chance.point, "lag \(lag): held at the glove")
            XCTAssertEqual(at.position, chance.point, "lag \(lag): still at the glove when the miss arrives")
            XCTAssertLessThanOrEqual(abs(at.height - before.height), 0.2 + 1e-9, "lag \(lag): the juggle settles")
            XCTAssertEqual(frames[k].shot, frames[k - 1].shot, "lag \(lag): the camera holds on the drop")
            // Then on, never more than a stride a frame (the flight at its pace and a little more while it
            // catches up), and well on its way down past the glove by the end.
            for i in 1..<frames.count where i != k {
                let step = (frames[i].ball.position - frames[i - 1].ball.position).length
                XCTAssertLessThanOrEqual(step, 1.5, "lag \(lag) at \(frames[i].now)")
                XCTAssertLessThanOrEqual(abs(frames[i].ball.height - frames[i - 1].ball.height), 1.5,
                                         "lag \(lag) at \(frames[i].now)")
            }
            XCTAssertGreaterThan(frames.count - k, 10, "lag \(lag): drawn on after the miss")
            XCTAssertGreaterThan((frames[frames.count - 1].ball.position - chance.point).length, 1,
                                 "lag \(lag): on past the glove")
        }
    }

    /// A tap long before the ball comes down misses a foul pop-up at once on the host, but the call ("Foul ball")
    /// shows only once the ball has reached the glove spot, as for a fair ball dropped, not while it is still on
    /// its way up. A plain foul still calls at once.
    func testAnEarlyMissIsCalledOnceTheBallGetsThere() throws {
        let found = try XCTUnwrap(Self.foulInTheAir { ball in
            B.flightFoulPlay(ball, quality: 1, bases: 0, outs: 0, difficulty: .easy).map { $0.chance.time > 1 } ?? false
        }, "a foul pop-up with time for an early tap")
        var state = found.state
        let chance = try XCTUnwrap(state.chance)
        let fielder = try XCTUnwrap(chance.by)
        while B.phaseElapsed(state) < 0.5 - 1e-9 { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
        let early = B.phaseElapsed(state)
        XCTAssertLessThan(early, chance.time - chance.window, "early")
        _ = try B.reduce(&state, .action(.field(B.CatchAttempt(pitch: state.pitchNumber, time: early)), from: fielder))
        let view = B.publicView(state)
        XCTAssertEqual(view.foul, chance, "missed")
        XCTAssertEqual(view.call, .foul)
        XCTAssertEqual(B.callRevealTime(view), chance.time + 0.2, accuracy: 1e-9, "called once the ball gets there")
        XCTAssertGreaterThan(B.callRevealTime(view), early)
        let plain = try XCTUnwrap(Self.foulInTheAir { !Self.reachable($0) }, "a plain foul").state
        XCTAssertEqual(B.callRevealTime(B.publicView(plain)), 0.2, "a plain foul calls at once")
    }

    /// A fielder who held their thumb in the wrong place and lifted in time is told to run to the shadow, and still
    /// is once the host's miss arrives (it is still their play), as with a fair ball dropped.
    func testRunToTheShadowStaysWhenTheMissArrives() throws {
        let found = try XCTUnwrap(Self.foulInTheAir(drops: true) { ball in
            B.flightFoulPlay(ball, quality: 1, bases: 0, outs: 0, difficulty: .easy)
                .map { B.chaseBandOpens($0.chance) > 0.8 && !$0.chance.dive } ?? false
        }, "a foul pop-up to run to (steered the wrong way on the host)")
        var state = found.state
        let chance = try XCTUnwrap(state.chance)
        let phone = BaseballClient(me: try XCTUnwrap(chance.by))
        phone.steeringEnabled = true
        phone.receive(B.publicView(state), at: 0)
        let home = B.fielderHomes[chance.fielder]
        _ = phone.chaseDown(at: home + (home - chance.point).normalized * 11, now: 0.1)
        _ = phone.chaseUp(now: chance.time)
        XCTAssertEqual(phone.myCatchMade, false)
        XCTAssertTrue(phone.missedTheSpot)
        // The host never got the try; the window closes and the miss arrives.
        while state.chance != nil { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
        phone.receive(B.publicView(state), at: B.phaseElapsed(state))
        XCTAssertNotNil(phone.view?.foul)
        XCTAssertEqual(phone.myCatchMade, false, "still my try")
        XCTAssertTrue(phone.missedTheSpot, "still run to the shadow")
    }

    // MARK: Around the catch

    /// Ticks the play until it is on the board (the throw thrown and called, the play's own clock run out).
    static func untilSettled(_ state: inout B.State) throws {
        var steps = 0
        while state.phase == .play, state.hit == nil || (state.run != nil && state.run?.done == nil), steps < 1200 {
            _ = try B.reduce(&state, .tick(elapsed: B.dt))
            steps += 1
        }
    }

    /// A foul catch the runner on third tags up on (sent with a Run once it is caught) goes through the tag-up's
    /// throw choice like a fair one: the fielder who caught it picks (or is given) the throw, the call is made as it
    /// gets there, and the play stays a caught foul. (No foul ball on this field is caught deep enough as a fly to tag,
    /// `testACaughtFoulIsTheOutAFairCatchThereWouldBe`, so the caught record here is the deep fly's, made the way
    /// `flightFoulPlay` makes one.)
    func testATagUpThrowAfterAFoulCatch() throws {
        // Caught by someone other than the catcher: a throw home needs a fielder covering home (the catcher), and
        // a catcher who caught it himself has nobody to throw to.
        let found = try XCTUnwrap(Self.foulInTheAir(bases: 0b100) { ball in
            // (Within the infield's arm, `infieldThrow`: since the tag counts in the race, Nov 23, a throw home from
            // a foul caught deep down the line no longer beats a runner tagging from third, so nothing lights.)
            B.flightFoulPlay(ball, quality: 1, bases: 0b100, outs: 0, difficulty: .easy).map {
                $0.chance.fielder != 1 && $0.chance.point.length < B.infieldThrow - 4
            } ?? false
        }, "a foul pop-up, third taken")
        var state = found.state
        let chance = try XCTUnwrap(state.chance)
        var deep = try XCTUnwrap(state.ifFielded)
        deep.kind = .flyOut
        B.settle(&deep, runners: [0, 1, 2, 4], bases: state.bases)
        XCTAssertEqual(deep.runs, 1)
        state.ifFielded = deep
        let fielder = try XCTUnwrap(chance.by)
        while B.phaseElapsed(state) < chance.time - 1e-9 { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
        _ = try B.reduce(&state, .action(.field(B.CatchAttempt(pitch: state.pitchNumber, time: chance.time)),
                                         from: fielder))
        // A person's runner tags up only when told: the fielder holds the ball with nothing to throw at, then the
        // Run lights home.
        XCTAssertEqual(state.throwChoice?.targets, [], "nobody running yet")
        let by = try XCTUnwrap(state.run?.by)
        let go = B.RunCall(pitch: state.pitchNumber, seq: 1, runner: 3, go: true, time: B.phaseElapsed(state))
        _ = try B.reduce(&state, .action(.run(go), from: by))
        // The fielders read the Run once the runner has acted on it (`Baseball.fielderReaction`, Nov 23: no
        // reading intent), then home lights.
        let seen = B.phaseElapsed(state) + B.fielderReaction + 0.05
        while B.phaseElapsed(state) < seen, state.throwChoice?.targets.isEmpty == true {
            _ = try B.reduce(&state, .tick(elapsed: B.dt))
        }
        let choice = try XCTUnwrap(state.throwChoice, "the tag-up's throw choice")
        XCTAssertEqual(choice.targets, [4])
        XCTAssertEqual(state.chance?.foul, true, "still the foul pop-up's chance while the throw is picked")
        XCTAssertNil(state.foulMiss)
        try Self.untilSettled(&state)
        let hit = try XCTUnwrap(state.hit, "the throw settled it")
        XCTAssertEqual(hit.fielded, true)
        XCTAssertEqual(hit.chance?.foul, true)
        XCTAssertNotNil(hit.throwTo)
        XCTAssertEqual(hit.runners[0], 0, "the batter is out")
        XCTAssertTrue(hit.runners[3] == 4 || hit.runners[3] == 0, "the runner scored or was thrown out")
        XCTAssertEqual(state.outs, hit.outs)
        XCTAssertNil(B.publicView(state).foul)
    }

    /// A foul caught for the third out ends the half, as any third out does: the runner left on base doesn't
    /// score, and the other side comes up.
    func testAFoulCatchCanBeTheThirdOut() throws {
        let found = try XCTUnwrap(Self.foulInTheAir(outs: 2, bases: 0b001) { Self.reachable($0) }, "two out")
        var state = found.state
        let chance = try XCTUnwrap(state.chance)
        let half = state.half, runs = state.runs
        while B.phaseElapsed(state) < chance.time - 1e-9 { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
        _ = try B.reduce(&state, .action(.field(B.CatchAttempt(pitch: state.pitchNumber, time: chance.time)),
                                         from: try XCTUnwrap(chance.by)))
        let hit = try XCTUnwrap(state.hit)
        XCTAssertEqual(hit.chance?.foul, true)
        XCTAssertEqual(hit.runs, 0)
        XCTAssertEqual(state.outs, 3)
        try Self.playOut(&state)
        XCTAssertNotEqual(state.half, half, "the other side comes up")
        XCTAssertEqual(state.outs, 0)
        XCTAssertEqual(state.bases, 0)
        XCTAssertEqual(state.runs, runs, "nobody scored")
    }

    /// Someone leaves while a foul pop-up hangs: the fielder running it (the chance carries on without them, and
    /// drops if nobody takes it, a foul ball), or the batter (their at-bat ends with the play, missed or not, and
    /// the next batter steps in on a fresh count).
    func testAPlayerLeavingDuringAFoulChance() throws {
        // The fielder running it.
        do {
            var state = try XCTUnwrap(Self.foulInTheAir(drops: true) { Self.reachable($0) }, "a foul pop-up").state
            let chance = try XCTUnwrap(state.chance)
            let fielder = try XCTUnwrap(chance.by)
            let batter = state.batter
            _ = try B.reduce(&state, .playerLeft(fielder))
            XCTAssertFalse(state.finished, "two a side: the match goes on")
            let open = try XCTUnwrap(state.chance, "the chance carries on")
            XCTAssertEqual(open.foul, true)
            XCTAssertNotEqual(open.by, fielder)
            // The one who takes over has run nothing yet: the fielder runs under it by themselves and a routine
            // ball catches itself (`Baseball.catchesItself`), a foul out; one they can't get to drops, a foul ball.
            let caughtItself = B.catchesItself(open, route: state.route)
                && !B.routineMisplays(open, pitch: state.pitchNumber)
            while state.chance != nil, state.hit == nil { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
            if caughtItself {
                XCTAssertEqual(state.hit?.fielded, true, "caught by itself: a foul out")
                XCTAssertEqual(state.hit?.chance?.foul, true)
                try Self.playOut(&state)
                XCTAssertNotEqual(state.batter, batter, "the next batter steps in")
                XCTAssertFalse(state.left.contains(state.fieldBy ?? fielder), "a fielder still there runs the next one")
            } else {
                XCTAssertEqual(state.call, .foul, "nobody took it: a foul ball")
                XCTAssertNotNil(B.publicView(state).foul)
                XCTAssertEqual(state.strikes, 1)
                try Self.playOut(&state)
                XCTAssertEqual(state.batter, batter, "the at-bat goes on")
                XCTAssertFalse(state.left.contains(state.fieldBy ?? fielder), "a fielder still there runs the next one")
            }
        }
        // The batter.
        do {
            var state = try XCTUnwrap(Self.foulInTheAir(strikes: 1, drops: true) { Self.reachable($0) },
                                      "a foul pop-up").state
            let batter = try XCTUnwrap(state.batter)
            _ = try B.reduce(&state, .playerLeft(batter))
            XCTAssertEqual(state.chance?.foul, true, "their ball is still in the air")
            XCTAssertTrue(state.atBatOver)
            while state.chance != nil { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
            XCTAssertEqual(state.call, .foul)
            try Self.playOut(&state)
            XCTAssertNotEqual(state.batter, batter, "the next batter steps in")
            XCTAssertEqual(state.strikes, 0, "on a fresh count")
            XCTAssertEqual(state.outs, 0)
        }
    }
}
