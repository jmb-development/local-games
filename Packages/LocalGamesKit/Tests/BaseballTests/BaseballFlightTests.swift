import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Real batted-ball flight (`Baseball.BallFlight`, `Baseball.flightPlay`): one continuous flight that decides the
/// play and is the ball every phone draws. Checked on thousands of swings: the same flight every time, no jumps,
/// the wall and the foul lines as the scene stands them, every chance within a fielder's reach and every ball that
/// drops in out of everyone's, and the drawn ball on the judged one.
final class BaseballFlightTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    // MARK: Plays

    struct Play {
        var ball: B.BattedBall
        var bases: Int
        var outs: Int
        var auto: B.HitRecord
        var contest: (chance: B.FieldChance, fielded: B.HitRecord, missed: B.HitRecord)?
        var flight: B.BallFlight { B.ballFlight(launch) }
        var launch: B.BallLaunch { B.BallLaunch(speed: ball.speed, launch: ball.launch, spray: ball.spray) }
    }

    /// Fair balls in play from swings of every kind (early, late, over, under, soft, hard), with runners and outs.
    static let plays: [Play] = {
        var rng = GameRNG(seed: 2024)
        var out: [Play] = []
        for _ in 0..<6000 {
            let y = Double.random(in: -1...1, using: &rng)
            let kind: B.PitchKind = [.simmer, .swirl].randomElement(using: &rng)!
            let pitch = B.PitchRecord(number: 1, kind: kind, x: 0, y: y, aimX: 0, aimY: y)
            // Timed within about two thirds of the window either way (0.11 s): since the Nov 23 foul rules a swing
            // further off is pulled or pushed foul (`Baseball.timingSpray`), so the wider spread this used (0.15 s,
            // when only 5 % of contact went foul) left too few fair balls of some kinds.
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + Double.random(in: -0.11...0.11, using: &rng),
                                height: y + Double.random(in: -0.4...0.4, using: &rng),
                                power: Double.random(in: 0.15...1, using: &rng),
                                x: Double.random(in: -0.15...0.15, using: &rng))
            guard let c = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.flightBattedBall(c, pitch: pitch, difficulty: .easy, rng: &rng)
            guard !ball.isFoul else { continue }
            let bases = Int.random(in: 0...7, using: &rng), outs = Int.random(in: 0...2, using: &rng)
            let play = B.flightPlay(ball, bases: bases, outs: outs, difficulty: .easy, rng: &rng)
            out.append(Play(ball: ball, bases: bases, outs: outs, auto: play.auto, contest: play.contest))
        }
        return out
    }()

    /// Launches covering the whole range a spoon can give, foul ones too.
    static let launches: [B.BallLaunch] = {
        var rng = GameRNG(seed: 77)
        return (0..<1500).map { _ in
            B.BallLaunch(speed: Double.random(in: 5...110, using: &rng), launch: Double.random(in: -12...70, using: &rng),
                         spray: Double.random(in: -60...60, using: &rng))
        }
    }()

    func testThePlaysCoverEveryKindOfBall() {
        var kinds: [B.HitKind: Int] = [:]
        var dives = 0, grounders = 0, flies = 0, caroms = 0
        for p in Self.plays {
            kinds[p.auto.kind, default: 0] += 1
            if let c = p.contest?.chance {
                if c.dive { dives += 1 } else if c.hang == 0 { grounders += 1 } else { flies += 1 }
            }
            if let wall = p.flight.wall, !p.flight.over, wall.time > 0 { caroms += 1 }
        }
        for kind in [B.HitKind.single, .double, .triple, .homeRun, .groundOut, .doublePlay, .lineOut, .flyOut, .popOut] {
            XCTAssertGreaterThan(kinds[kind] ?? 0, 10, "\(kind)")
        }
        XCTAssertGreaterThan(dives, 50)
        XCTAssertGreaterThan(grounders, 200)
        XCTAssertGreaterThan(flies, 200)
        XCTAssertGreaterThan(caroms, 30)
    }

    // MARK: The gate

    func testTheGateIsOnInEveryBuild() {
        XCTAssertEqual(B.realFlightOn(testBuild: false), B.realFlightInAppStoreBuilds, "App Store builds follow the gate")
        XCTAssertTrue(B.realFlightOn(testBuild: true))
        let players = [PlayerInfo].sample(2)
        XCTAssertFalse(B.initialState(players: players, seed: 1, chase: true, flight: false).realFlightOn)
        XCTAssertTrue(B.initialState(players: players, seed: 1, chase: true, flight: true).realFlightOn)
    }

    /// With the gate off, whole bot games are the rules table's: no play carries a launch or the real-flight mark
    /// (and the recorded old plays, `testNobodyPicksAndTheOldPlayHappens`, still come out the same). With it on,
    /// every ball in play does.
    func testWholeGamesFollowTheGate() throws {
        for flight in [false, true] {
            var balls = 0
            // Four games: the mercy rule ends some early.
            for seed in 1...4 as ClosedRange<UInt64> {
                var players = [PlayerInfo].sample(2)
                for i in players.indices { players[i].isBot = true }
                var state = B.initialState(players: players, seed: seed, chase: true, flight: flight)
                var bots = players.enumerated().map {
                    BaseballBot(me: $0.element.id, skill: BotSkill(level: 0.5), seed: seed &+ UInt64($0.offset))
                }
                var now = 0.0, last = -1
                while !state.finished, now < 3600 {
                    now += B.dt
                    _ = try B.reduce(&state, .tick(elapsed: B.dt))
                    let view = B.publicView(state)
                    for i in bots.indices {
                        let ctx = BotContext<B>(me: bots[i].me, players: players, publicView: view,
                                                privateView: B.PrivateView(),
                                                localState: B.makeLocalState(me: bots[i].me, players: players),
                                                skill: bots[i].skill, now: now)
                        for action in bots[i].act(ctx).actions { _ = try B.reduce(&state, .action(action, from: bots[i].me)) }
                    }
                    if let chance = state.chance { XCTAssertEqual(chance.flight != nil, flight) }
                    if let hit = state.hit, last != state.pitchNumber {
                        last = state.pitchNumber
                        balls += 1
                        XCTAssertEqual(hit.realFlight == true, flight, "seed \(seed)")
                        XCTAssertEqual(hit.chance.map { $0.flight != nil } ?? flight, flight)
                    }
                }
                XCTAssertTrue(state.finished)
            }
            XCTAssertGreaterThan(balls, 60)
        }
    }

    /// A phone previews and guesses at its own hit by the match's rules, read from the host's view, whatever its
    /// own build has (`Baseball.realFlight` is this build's, and these matches set theirs either way): a host
    /// without real flight and a phone with it preview the rules table's ball, and the other way round the flight's.
    /// The view carries the setting only when it is on, so a view from a host without it decodes as off.
    func testThePhoneFollowsTheMatchNotItsBuild() throws {
        for flight in [false, true] {
            var swung = 0
            for seed in 1...40 as ClosedRange<UInt64> {
                var sim = Table(playerCount: 2, seed: seed)
                sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, flight: flight))
                guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { continue }
                let phone = BaseballClient(me: batter)
                try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: pitcher)
                let view = sim.publicView()
                XCTAssertEqual(view.realFlight, flight ? true : nil, "the view says only when it is on")
                let wire = try XCTUnwrap(String(data: GameCoding.encoder.encode(view), encoding: .utf8))
                XCTAssertEqual(wire.contains("\"rf\""), flight, "left out of the wire when off")
                phone.receive(try GameCoding.decoder.decode(B.PublicView.self, from: GameCoding.encoder.encode(view)), at: 0)
                XCTAssertEqual(phone.realFlightEnabled, flight)
                guard let p = view.pitch else { continue }
                phone.setAim(Vec2(p.x, p.y))
                guard case .swing? = phone.swing(power: 0.7, at: p.plateTime), let preview = phone.myPreview else {
                    continue
                }
                swung += 1
                XCTAssertEqual(preview.real, flight, "seed \(seed): previewed by the match's rules")
                let contact = try XCTUnwrap(phone.myContact)
                let expected = flight ? B.flightPreview(contact, pitch: p, difficulty: phone.level)
                    : B.ballPreview(contact, pitch: p, difficulty: phone.level)
                XCTAssertEqual(preview, expected)
                if flight, !preview.isFoul, let guess = phone.myGuess {
                    var rng = GameRNG(seed: 1)
                    let play = B.flightPlay(preview, bases: view.bases, outs: view.outs, difficulty: phone.level,
                                            rng: &rng)
                    XCTAssertEqual(guess.chance, play.contest?.chance, "guessed by flightPlay")
                    XCTAssertEqual(guess.hit, play.contest == nil ? play.auto : nil)
                }
            }
            XCTAssertGreaterThan(swung, 10)
        }
    }

    // MARK: The flight

    /// The same launch gives the same flight, knot for knot, however and in whatever order it is computed, and the
    /// same swing gives the same play.
    func testAFlightIsTheSameEveryTime() {
        let fresh = Self.launches.map { B.BallFlight($0) }
        let cached = Self.launches.reversed().map { B.ballFlight($0) }.reversed()
        for (a, b) in zip(fresh, cached) { XCTAssertEqual(a, b) }
        for (launch, flight) in zip(Self.launches.prefix(50), fresh) { XCTAssertEqual(B.BallFlight(launch), flight) }
        for p in Self.plays.prefix(300) {
            var r1 = GameRNG(seed: 5), r2 = GameRNG(seed: 5)
            let a = B.flightPlay(p.ball, bases: p.bases, outs: p.outs, difficulty: .easy, rng: &r1)
            let b = B.flightPlay(p.ball, bases: p.bases, outs: p.outs, difficulty: .easy, rng: &r2)
            XCTAssertEqual(a.auto, b.auto)
            XCTAssertEqual(a.contest?.chance, b.contest?.chance)
            XCTAssertEqual(a.contest?.fielded, b.contest?.fielded)
            XCTAssertEqual(a.contest?.missed, b.contest?.missed)
        }
    }

    /// A launch on the wire is a tenth of a unit, a tenth of a degree: what the host flies is what a phone reads.
    func testTheLaunchIsWhatTheWireCarries() throws {
        for launch in Self.launches.prefix(200) {
            let back = try GameCoding.decoder.decode(B.BallLaunch.self, from: GameCoding.encoder.encode(launch))
            XCTAssertEqual(back, launch)
            XCTAssertEqual(B.ballFlight(back), B.ballFlight(launch))
        }
    }

    /// The ball never jumps: through every bounce, carom and glance off the wall's top it is where it was a moment
    /// before, it is never below the ground, and between samples it moves no faster than its fastest knot (give or
    /// take the 1% or so the smooth curve between knots can overshoot by; a jump would be whole units).
    func testTheBallNeverJumps() {
        for launch in Self.launches {
            let flight = B.ballFlight(launch)
            for knot in flight.knots {
                let q = flight.position(at: knot.t)
                XCTAssertLessThan(simdLength(q - knot.p), 1e-9)
            }
            for event in flight.events {
                let gap = simdLength(flight.position(at: event.time + 1e-6) - flight.position(at: event.time - 1e-6))
                XCTAssertLessThan(gap, 1e-3, "\(launch) at \(event.kind)")
            }
            let fastest = flight.knots.map { max(simdLength($0.vIn), simdLength($0.vOut)) }.max() ?? 0
            let dt = 1.0 / 500
            var last = flight.position(at: 0)
            for k in 1...Int((flight.end.time + 0.5) / dt) {
                let q = flight.position(at: Double(k) * dt)
                XCTAssertGreaterThanOrEqual(q.z, 0)
                XCTAssertLessThanOrEqual(simdLength(q - last), fastest * 1.05 * dt + 1e-9, "\(launch) at \(Double(k) * dt)")
                last = q
            }
            XCTAssertEqual(flight.position(at: flight.end.time + 5), flight.end.point)
        }
    }

    // MARK: The wall

    /// The wall is where the scene stands it, and its height lives in one place (`SpoonBallFraming.wallHeight`).
    func testTheWallIsTheScenesWall() {
        XCTAssertEqual(F.drawnHeight(B.wallTop), F.wallHeight, accuracy: 1e-5, "the drawn ball just clears the wall")
        XCTAssertLessThan(F.drawnHeight(B.wallTop - 0.01), F.wallHeight)
        XCTAssertEqual(B.fenceDistance, Double(F.wallRadius - F.wallDepth / 2), accuracy: 1e-9,
                       "the inner face of the wall is the fence")
        for panel in 0..<16 {
            let bearing = F.wallBearing(panel: panel) * .pi / 180
            let middle = SIMD3<Double>(B.fenceDistance * sin(bearing), B.fenceDistance * cos(bearing), 0)
            XCTAssertEqual(B.wallReach(middle), B.fenceDistance, accuracy: 1e-6, "panel \(panel)")
        }
    }

    /// The rules' wall and ball are fixed numbers (`wallTop`, `flightBallRadius`, `wallThickness`, the panels),
    /// and at today's proportions (people at 1.0, the zone as designed) they are the drawing's: the drawn ball
    /// (`drawnHeight`) is just clear of the drawn wall at the rules' top (found afresh by halving, as it once was
    /// computed), the drawn tomato is the rules' ball and is drawn where the field maths has it, and the scene's
    /// panels stand where the rules' do. If the drawing's knobs move, this says the rules no longer match it,
    /// rather than the rulings moving with the art. With smaller people (and the zone fitted or not) the tomato
    /// shrinks but the rules' ball doesn't: then the drawn ball still meets the wall (`drawnBallMeetsTheWall`).
    func testTheRulesWallIsTheDrawnWall() {
        SpoonBallProportions.trying = 1
        SpoonBallProportions.tryingZoneFit = 0
        defer {
            SpoonBallProportions.trying = nil
            SpoonBallProportions.tryingZoneFit = nil
        }
        var low = 0.0, high = 1.0
        while F.drawnHeight(high) < F.wallHeight { high *= 2 }
        for _ in 0..<80 {
            let mid = (low + high) / 2
            if F.drawnHeight(mid) < F.wallHeight { low = mid } else { high = mid }
        }
        XCTAssertEqual(B.wallTop, high, "where the drawn ball clears the drawn wall")
        XCTAssertEqual(B.flightBallRadius, Double(F.ballRadius), "the drawn tomato")
        XCTAssertEqual(B.wallThickness, Double(F.wallDepth))
        XCTAssertEqual(B.flightWallPanels, F.wallPanels)
        for panel in 0..<F.wallPanels {
            XCTAssertEqual(B.flightWallBearing(panel: panel), F.wallBearing(panel: panel), "panel \(panel)")
            XCTAssertEqual(B.wallNormals[panel], B.polar(1, F.wallBearing(panel: panel)))
        }
        for launch in Self.wallFlights {
            let flight = B.ballFlight(launch)
            var t = 0.0
            while t < flight.end.time {
                let q = flight.position(at: t)
                XCTAssertEqual(F.drawnSpot(Vec2(q.x, q.y)), Vec2(q.x, q.y), "\(launch) at \(t): drawn where it is")
                t += 0.05
            }
        }
        drawnBallMeetsTheWall("today")
        // Smaller people, with the zone as designed and fitted to the batter: a smaller tomato, the same rulings.
        for fit: Float in [0, 1] {
            SpoonBallProportions.trying = 0.4
            SpoonBallProportions.tryingZoneFit = fit
            XCTAssertLessThan(Double(F.ballRadius), B.flightBallRadius - 0.5, "the tomato is smaller (fit \(fit))")
            drawnBallMeetsTheWall("people at 0.4, fit \(fit)")
        }
    }

    /// Deep flights that reach the wall, caroms and home runs alike.
    static let wallFlights: [B.BallLaunch] = {
        var rng = GameRNG(seed: 31)
        return (0..<3000).map { _ in
            B.BallLaunch(speed: Double.random(in: 55...115, using: &rng), launch: Double.random(in: 5...45, using: &rng),
                         spray: Double.random(in: -44...44, using: &rng))
        }.filter { B.ballFlight($0).wall != nil }
    }()

    /// At the proportions in force, the drawn tomato (`F.ballRadius`, drawn at `F.drawnSpot`) meets the wall's inner
    /// face exactly when the rules' ball caroms off it, never short of it and never through it, and is never
    /// pulled along faster than three times the ball itself; in foul ground, where there is no wall, it is drawn
    /// where it is, and along the wall past the poles it never jumps.
    func drawnBallMeetsTheWall(_ label: String) {
        let radius = Double(F.ballRadius)
        func edge(_ q: SIMD3<Double>) -> Double {
            let spot = F.drawnSpot(Vec2(q.x, q.y))
            return B.wallReach(SIMD3(spot.x, spot.y, 0)) + radius
        }
        var caroms = 0
        for launch in Self.wallFlights {
            let flight = B.ballFlight(launch)
            guard let wall = flight.wall else { continue }
            if !flight.over {
                caroms += 1
                XCTAssertEqual(edge(wall.point), B.fenceDistance, accuracy: 1e-6, "\(label): \(launch) touches the wall")
            }
            var t = 0.0, last: (raw: Vec2, drawn: Vec2)?
            while t < flight.end.time {
                let q = flight.position(at: t)
                if !flight.over {
                    XCTAssertLessThanOrEqual(edge(q), B.fenceDistance + 1e-6, "\(label): \(launch) at \(t), never through")
                }
                let raw = Vec2(q.x, q.y), drawn = F.drawnSpot(raw)
                if let last {
                    XCTAssertLessThanOrEqual((drawn - last.drawn).length, 3 * (raw - last.raw).length + 1e-9,
                                             "\(label): \(launch) at \(t), no jump")
                }
                last = (raw, drawn)
                t += 0.01
            }
        }
        XCTAssertGreaterThan(caroms, 100, label)
        // Foul ground has no wall: a ball clear of the lines by the rules' ball's radius is drawn where it is.
        var foul = 0
        for launch in Self.launches where abs(launch.spray) > B.foulAngle {
            let flight = B.ballFlight(launch)
            var t = 0.0
            while t < flight.end.time {
                let q = flight.position(at: t)
                let p = Vec2(q.x, q.y)
                if (abs(p.x) - p.y) / 2.0.squareRoot() >= B.flightBallRadius {
                    XCTAssertEqual(F.drawnSpot(p), p, "\(label): \(launch) at \(t), no wall in foul ground")
                    if B.wallReach(q) > B.fenceDistance - B.flightBallRadius - F.wallNudgeRamp { foul += 1 }
                }
                t += 0.05
            }
        }
        XCTAssertGreaterThan(foul, 20, "\(label): foul balls out by the wall's line")
        // Along the wall across the foul lines, by the poles: the drawn ball never jumps.
        for side in [-1.0, 1] {
            for depth in [B.fenceDistance - B.flightBallRadius - 0.5, B.fenceDistance - B.flightBallRadius,
                          B.fenceDistance + 1] {
                var last = F.drawnSpot(B.polar(depth, side * 40)), raw = B.polar(depth, side * 40)
                var degrees = 40.0
                while degrees < 52 {
                    degrees += 0.01
                    let p = B.polar(depth, side * degrees), drawn = F.drawnSpot(p)
                    XCTAssertLessThanOrEqual((drawn - last).length, 3 * (p - raw).length + 1e-9,
                                             "\(label): at the pole, \(depth) at \(degrees)")
                    last = drawn
                    raw = p
                }
            }
        }
    }

    /// A ball still over the wall's top as it reaches the inner face is a home run; lower, it comes back off the
    /// panel, and no ball ever goes through the wall.
    func testOverTheWallIsAHomeRunAndLowerCaromsBack() {
        var over = 0, caroms = 0
        var rng = GameRNG(seed: 31)
        let deep = (0..<3000).map { _ in
            B.BallLaunch(speed: Double.random(in: 55...115, using: &rng), launch: Double.random(in: 5...45, using: &rng),
                         spray: Double.random(in: -44...44, using: &rng))
        }
        let face = B.fenceDistance - B.flightBallRadius
        for launch in deep + Self.launches {
            let flight = B.ballFlight(launch)
            guard let wall = flight.wall else {
                XCTAssertFalse(flight.over)
                continue
            }
            XCTAssertFalse(flight.isFoul, "the wall stands only in fair territory")
            XCTAssertEqual(B.wallReach(wall.point), face, accuracy: 1e-6, "\(launch) met the inner face")
            if flight.over {
                over += 1
                XCTAssertGreaterThanOrEqual(wall.point.z, B.wallTop - 1e-9, "\(launch)")
                XCTAssertTrue(flight.homeRun)
            } else {
                caroms += 1
                XCTAssertLessThan(wall.point.z, B.wallTop, "\(launch)")
                XCTAssertFalse(flight.homeRun)
                // Back off the panel: never past the face, and on the way back in just after.
                var t = 0.0
                while t < flight.end.time {
                    XCTAssertLessThanOrEqual(B.wallReach(flight.position(at: t)), face + 1e-6, "\(launch) at \(t)")
                    t += 0.01
                }
                XCTAssertLessThan(B.wallReach(flight.position(at: wall.time + 0.05)), face, "\(launch)")
            }
        }
        XCTAssertGreaterThan(over, 100)
        XCTAssertGreaterThan(caroms, 100)
        // The play goes by the flight: a home run exactly when it went over.
        for p in Self.plays { XCTAssertEqual(p.auto.kind == .homeRun, p.flight.homeRun, "\(p.launch)") }
    }

    // MARK: Fair or foul

    /// The foul lines: past the bases a ball is judged where it lands, in front of them where it passes them or
    /// stops, and one that reaches the wall is fair. Flights go straight out along their spray, so a ball is foul
    /// exactly when its spray is outside the lines.
    func testFairOrFoulByTheFoulLines() {
        // Flies, liners, grounders and dribblers just inside and just outside each line.
        for (speed, launch) in [(80.0, 35.0), (70, 12), (60, -8), (9, -6), (4, 30)] {
            for side in [-1.0, 1] {
                XCTAssertFalse(B.ballFlight(B.BallLaunch(speed: speed, launch: launch, spray: side * 44.8)).isFoul,
                               "\(speed) \(launch) just fair")
                XCTAssertTrue(B.ballFlight(B.BallLaunch(speed: speed, launch: launch, spray: side * 45.2)).isFoul,
                              "\(speed) \(launch) just foul")
            }
        }
        for launch in Self.launches {
            XCTAssertEqual(B.ballFlight(launch).isFoul, abs(launch.spray) > B.foulAngle, "\(launch)")
        }
        // A foul ball is never in play.
        var rng = GameRNG(seed: 3)
        for _ in 0..<2000 {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + Double.random(in: -0.2...0.2, using: &rng),
                                height: y + Double.random(in: -0.4...0.4, using: &rng),
                                power: Double.random(in: 0.15...1, using: &rng), x: 0)
            guard let c = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.flightBattedBall(c, pitch: pitch, difficulty: .easy, rng: &rng)
            XCTAssertEqual(ball.isFoul, c.quality < B.foulTipQuality || abs(ball.spray) > B.foulAngle)
        }
    }

    // MARK: Who can get there

    /// How much room fielder `index`, setting off from where they stand, has to reach `ball` at `time`, worked out
    /// here from the fielding rules themselves: a reaction, then running at `fielderSpeed`, plus `fielderReach`
    /// (and `extra` for a dive); an infielder may also cut a ground ball off sideways as the rules table has them.
    /// A ball by the wall is in reach from the spot just inside it where a fielder stands to play it, as a steered
    /// fielder's reach is judged (`chaseGap`).
    static func room(_ index: Int, ball: Vec2, at time: Double, extra: Double = 0, ground: Bool = false) -> Double {
        let home = B.fielderHomes[index]
        let reach = B.fielderReach + extra
        let gap = min((ball - home).length, (B.insideWall(ball) - home).length)
        var room = reach + B.fielderSpeed * max(0, time - B.fieldReaction) - gap
        if ground, index != 1, index <= 5 { room = max(room, reach + B.diveSpeed * (time + B.cutOffLate) - gap) }
        return room
    }

    /// Who may play a ball there at all: the catcher only near the plate, nobody in foul ground short of the bases.
    static func mayPlay(_ index: Int, _ ball: Vec2) -> Bool {
        if index == 1, ball.length >= 12 { return false }
        return !(ball.length < B.baseDistance && abs(ball.x) > ball.y)
    }

    /// A ball that rolls up to the wall and dies there, further out than a fielder can stand plus their reach
    /// (`fielderLimit` + `fielderReach`), is played from just inside the wall as a steered fielder's is
    /// (`chaseGap`): it is never out of everyone's reach for being there, the fielder picks it up as soon as they
    /// are within reach of that spot (not only once they stand on it), and they are drawn inside the wall, within
    /// reach of the ball or of the spot.
    func testARollerDyingAtTheWallIsPlayedFromInsideIt() {
        var rollers = 0
        for tenths in stride(from: 300, through: 1100, by: 3) {
            for launch in [-8.0, -4, 0, 4] {
                for spray in stride(from: -40.0, through: 40, by: 5) {
                    let l = B.BallLaunch(speed: Double(tenths) / 10, launch: launch, spray: spray)
                    let flight = B.ballFlight(l)
                    let rest = flight.end.ground
                    guard !flight.isFoul, !flight.homeRun, rest.length > B.fielderLimit + B.fielderReach,
                          rest.length < B.fenceDistance else { continue }
                    rollers += 1
                    let at = "\(l)"
                    for f in 2..<B.fielderHomes.count {
                        XCTAssertGreaterThanOrEqual(B.reachRoom(B.homeStarts[f], ball: rest, at: flight.end.time + 30),
                                                    0, "\(at): \(f) can get to it in the end")
                    }
                    var rng = GameRNG(seed: 3)
                    let ball = B.BattedBall(speed: l.speed, launch: l.launch, spray: l.spray, isFoul: false, real: true)
                    let play = B.flightPlay(ball, bases: 0, outs: 0, difficulty: .easy, rng: &rng)
                    if let chance = play.contest?.chance {
                        XCTAssertGreaterThanOrEqual(Self.room(chance.fielder, ball: chance.point, at: chance.time,
                                                              extra: chance.dive ? B.diveRange : 0,
                                                              ground: chance.hang == 0), -0.08, at)
                        continue
                    }
                    let hit = play.auto
                    let spot = Vec2(hit.fieldX, hit.fieldY)
                    let drawn = B.fielderPosition(hit.fielder, hit: hit, at: hit.fieldTime)
                    XCTAssertLessThanOrEqual(drawn.length, B.fielderLimit + 1e-9, "\(at): inside the wall")
                    XCTAssertLessThanOrEqual(min((spot - drawn).length, (B.insideWall(spot) - drawn).length),
                                             B.fielderReach + 0.08, "\(at): within reach of the ball or the spot")
                    if hit.fieldTime >= flight.end.time - 1e-9 {
                        // Picked up at rest: by the first fielder to come within reach.
                        let soonest = (2..<B.fielderHomes.count).map { f -> Double in
                            let home = B.fielderHomes[f]
                            let gap = min((rest - home).length, (B.insideWall(rest) - home).length)
                            return B.fieldReaction + max(0, gap - B.fielderReach) / B.fielderSpeed
                        }.min()!
                        XCTAssertLessThanOrEqual(hit.fieldTime, max(flight.end.time, B.fieldReady, soonest) + 0.011,
                                                 "\(at): picked up once a fielder is within reach")
                    }
                }
            }
        }
        XCTAssertGreaterThan(rollers, 20)
    }

    /// Every fielding chance is where its fielder can get to in time, the ball low enough to glove and the glove
    /// spot on the flight; and none comes sooner than a tap could be made.
    func testEveryChanceIsWithinAFieldersReach() throws {
        var checked = 0
        for p in Self.plays {
            guard let chance = p.contest?.chance else { continue }
            let launch = try XCTUnwrap(chance.flight)
            XCTAssertEqual(launch, p.launch)
            let flight = B.ballFlight(launch)
            let q = flight.position(at: chance.time)
            let ball = Vec2(q.x, q.y)
            XCTAssertLessThanOrEqual((ball - chance.point).length, 0.071, "the glove spot is on the flight")
            XCTAssertLessThanOrEqual(q.z, B.catchHeight + 1e-9, "low enough to glove")
            XCTAssertTrue(Self.mayPlay(chance.fielder, ball))
            let ground = chance.hang == 0
            let room = Self.room(chance.fielder, ball: ball, at: chance.time, extra: chance.dive ? B.diveRange : 0,
                                 ground: ground)
            XCTAssertGreaterThanOrEqual(room, -1e-9, "\(p.launch): fielder \(chance.fielder) at \(chance.time)")
            XCTAssertGreaterThanOrEqual(chance.time, ground || chance.dive ? B.fieldReady : B.airReady)
            if !ground && !chance.dive { XCTAssertLessThan(chance.time, flight.firstContact, "caught before it lands") }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 1500)
    }

    /// Every ball that drops in for a hit was out of everyone's reach while it was in the air (no catch, no dive,
    /// not straight at anyone), and every out made with no chance was right at a fielder who didn't have to move.
    func testEveryBallThatDropsInWasOutOfReach() {
        var dropIns = 0, reflexes = 0
        for p in Self.plays where p.contest == nil && p.auto.kind != .homeRun {
            let flight = p.flight
            let firstContact = flight.firstContact
            if p.auto.kind.isHit {
                dropIns += 1
                var t = 0.01
                while t < min(firstContact, flight.end.time) {
                    let q = flight.position(at: t)
                    let ball = Vec2(q.x, q.y)
                    if q.z <= B.catchHeight, ball.length < B.fenceDistance {
                        for f in 0..<B.fielderHomes.count where Self.mayPlay(f, ball) {
                            if t >= B.airReady {
                                XCTAssertLessThan(Self.room(f, ball: ball, at: t), 0, "\(p.launch): \(f) could catch it at \(t)")
                            } else {
                                XCTAssertGreaterThan((ball - B.fielderHomes[f]).length, B.fielderReach,
                                                     "\(p.launch): straight at \(f) at \(t)")
                            }
                        }
                    }
                    t = ((t + 0.01) * 100).rounded() / 100
                }
                if let landing = flight.landing, landing.time <= firstContact {
                    let at = (landing.time * 100 + B.gridSlack).rounded(.down) / 100
                    let q = flight.position(at: at)
                    let ball = Vec2(q.x, q.y)
                    if at >= B.fieldReady, q.z <= B.catchHeight, ball.length < B.fenceDistance {
                        for f in 0..<B.fielderHomes.count where Self.mayPlay(f, ball) {
                            XCTAssertLessThan(Self.room(f, ball: ball, at: at, extra: B.diveRange), 0,
                                              "\(p.launch): \(f) could dive for it")
                        }
                    }
                }
            } else {
                // An out with no chance: a reflex play, at a fielder within reach of where they stand.
                reflexes += 1
                let spot = Vec2(p.auto.fieldX, p.auto.fieldY)
                XCTAssertLessThanOrEqual((spot - B.fielderHomes[p.auto.fielder]).length, B.fielderReach + 0.08,
                                         "\(p.launch) \(p.auto.kind)")
                XCTAssertLessThan(p.auto.fieldTime, p.auto.hang > 0 ? B.airReady : B.fieldReady)
            }
        }
        XCTAssertGreaterThan(dropIns, 600)
        XCTAssertGreaterThan(reflexes, 20)
    }

    // MARK: Drawn is judged

    /// Every phone draws the ball the host judged: on its way to the glove it is the flight, nudged at most the
    /// glove spot's rounding and exactly on the glove spot when it gets there; on any other play it follows the
    /// flight to wherever it is picked up (eased onto the recorded spot at the end), past a glove that missed it the
    /// ball glancing off that glove (`misplayFlight`, the ball the host's pick-up was judged on), and a home run is
    /// the flight itself. Nothing the phones draw ever jumps.
    func testTheDrawnBallIsTheJudgedBall() {
        var settled = 0
        for p in Self.plays {
            let flight = p.flight
            // The host draws a play with a chance by how the chance went (`resolveCatch`: the fielded or the missed
            // record, the chance on it), never its untapped `auto` record (a dive's drop: the missed ending, picked
            // up off the loose ball, without the chance that ball comes off).
            var records: [B.HitRecord] = p.contest == nil ? [p.auto] : []
            if let contest = p.contest {
                let chance = contest.chance
                var t = 0.0
                while t <= chance.time {
                    let drawn = B.ballToGlove(chance, at: t), q = flight.position(at: t)
                    XCTAssertLessThanOrEqual((drawn.position - Vec2(q.x, q.y)).length, 0.071, "\(p.launch) at \(t)")
                    XCTAssertEqual(drawn.height, q.z, accuracy: 1e-12)
                    t += 0.01
                }
                let atGlove = B.ballToGlove(chance, at: chance.time)
                XCTAssertLessThan((atGlove.position - chance.point).length, 1e-9)
                for (record, fielded) in [(contest.fielded, true), (contest.missed, false)] {
                    var r = record
                    r.chance = chance
                    r.fielded = fielded
                    records.append(r)
                }
            }
            for hit in records {
                settled += 1
                XCTAssertEqual(hit.flightLaunch, p.launch)
                let caughtInAir = hit.chance.map { hit.fielded == true && $0.hang > 0 } ?? false
                // Past a glove that didn't hold it, the judged ball is the one glancing off it (`misplayFlight`).
                let loose = hit.kind == .homeRun ? nil : hit.chance.flatMap { hit.fielded == true ? nil : B.misplayFlight($0) }
                let end = hit.kind == .homeRun ? flight.end.time : hit.fieldTime
                var t = 0.0, last: Vec2?
                var lastHeight = 0.0
                while t <= end + 1.5 {
                    let drawn = B.ballInPlay(hit, at: t)
                    if let last {
                        // The ball, a throw or a toss: never faster than the hardest hit.
                        XCTAssertLessThanOrEqual((drawn.position - last).length, 130 * 0.01, "\(p.launch) \(hit.kind) at \(t)")
                        XCTAssertLessThanOrEqual(abs(drawn.height - lastHeight), 130 * 0.01, "\(p.launch) \(hit.kind) at \(t)")
                    }
                    last = drawn.position
                    lastHeight = drawn.height
                    if t <= end, !(caughtInAir && t > hit.chance!.time) {
                        let q = (loose != nil && t > hit.chance!.time ? loose! : flight).position(at: t)
                        let off = (drawn.position - Vec2(q.x, q.y)).length
                        // The glove spot's nudge (a tenth's rounding) easing out, the pick-up spot's easing in.
                        XCTAssertLessThanOrEqual(off, hit.kind == .homeRun ? 1e-12 : 0.15, "\(p.launch) \(hit.kind) at \(t)")
                        XCTAssertEqual(drawn.height, q.z, accuracy: 1e-9)
                    }
                    t += 0.01
                }
                if hit.kind != .homeRun, !caughtInAir, hit.choice == nil {
                    let picked = B.ballInPlay(hit, at: hit.fieldTime)
                    XCTAssertLessThan((picked.position - Vec2(hit.fieldX, hit.fieldY)).length, 1e-9,
                                      "picked up where the record says")
                }
            }
        }
        XCTAssertGreaterThan(settled, 6000)
    }

    /// The landing ring and the bearing a home run crosses the wall at are where the flight came down and went over.
    func testTheSceneMarksWhereTheFlightWent() {
        for p in Self.plays where p.auto.kind == .homeRun || (p.auto.kind.isHit && p.flight.landing != nil) {
            let flight = p.flight
            if let landing = flight.landing { XCTAssertEqual(B.landingSpot(p.auto), landing.ground) }
            if p.auto.kind == .homeRun, let wall = flight.wall {
                XCTAssertEqual(B.wallCrossingBearing(p.auto), atan2(wall.point.x, wall.point.y) * 180 / .pi, accuracy: 1e-9)
            }
        }
    }

    private func simdLength(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }
}
