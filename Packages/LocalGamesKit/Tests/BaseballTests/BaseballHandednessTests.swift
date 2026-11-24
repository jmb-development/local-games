import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// Left- and right-handed players (`AvatarLook.bats`, `.throwing`): a left-handed batter stands in the left
/// batter's box and is judged and drawn as the mirror of a right-handed one, so a pulled ball goes to right field.
final class BaseballHandednessTests: XCTestCase {
    typealias B = Baseball
    typealias S = SpoonBallSwing
    typealias Fig = SpoonBallFigure

    // MARK: Who bats left

    /// A person's own choice; a computer's seeded look; a person who never made a character bats right. The host
    /// says the batter's side in the view and on every swing, whatever a phone sent.
    func testTheHostSaysWhoBatsLeft() throws {
        var players = [PlayerInfo].sample(2)
        players[0].look = AvatarLook(bats: 1)
        players[1].look = AvatarLook()
        XCTAssertTrue(B.batsLeft(players[0]))
        XCTAssertFalse(B.batsLeft(players[1]))
        XCTAssertFalse(B.batsLeft(PlayerInfo(id: PlayerID("p9"), name: "Ivy")), "no character: right-handed")
        // Computers: their seeded look's hand (about three in ten bat left).
        let bots = (0..<200).map { PlayerInfo(id: PlayerID("b\($0)"), name: "Bot \($0)", isBot: true) }
        let lefties = bots.filter(B.batsLeft).count
        XCTAssertTrue((40...80).contains(lefties), "\(lefties) of 200 computers bat left")
        for bot in bots { XCTAssertEqual(B.batsLeft(bot), bot.displayLook.batsLeft) }

        var state = B.initialState(players: players, seed: 3)
        XCTAssertEqual(state.leftBatters, [players[0].id])
        state.batter = players[0].id
        XCTAssertEqual(B.publicView(state).batsLeft, true)
        state.batter = players[1].id
        XCTAssertNil(B.publicView(state).batsLeft, "right-handed: nothing sent, as before")
    }

    /// A computer bats for its side's whole lineup: over its nine turns a realistic share bat left whatever the
    /// computer's own hand, so a match against a right-handed computer still sees lefties (it used to see none).
    /// A person's turns are always their own side.
    func testAComputersSideSendsUpLefties() throws {
        for seed in UInt64(1)...20 {
            let players = [PlayerInfo(id: PlayerID("me"), name: "Me", look: AvatarLook()),
                           PlayerInfo(id: PlayerID("cpu"), name: "Gizmo \(seed)", isBot: true)]
            var state = B.initialState(players: players, seed: seed)
            var sides: [PlayerID: [Bool]] = [:]
            for half in 0...1 {
                state.half = half
                state.battingOrder[half] = 0
                for _ in 0..<B.lineupSize {
                    state.batter = B.nextBatter(&state)
                    let batter = try XCTUnwrap(state.batter)
                    sides[batter, default: []].append(B.publicView(state).batsLeft == true)
                }
            }
            XCTAssertEqual(sides[PlayerID("me")]?.contains(true), false, "a right-handed person always bats right")
            let lefties = sides[PlayerID("cpu")]?.filter { $0 }.count ?? 0
            XCTAssertTrue((1...5).contains(lefties), "seed \(seed): \(lefties) of 9 computer at-bats left-handed")
        }
    }

    /// A computer on the mound stands for its side's staff: each half-inning it pitches goes to the next arm, and
    /// most matches against it see a left-hander on its mound at some point (none did, with a right-handed
    /// computer). A person always pitches with their own hand. The hand goes out in the existing `pitcherThird`.
    func testAComputersStaffSendsOutLefties() throws {
        var matchesWithALefty = 0
        let matches = 40
        for seed in UInt64(1)...UInt64(matches) {
            let players = [PlayerInfo(id: PlayerID("me"), name: "Me", look: AvatarLook()),
                           PlayerInfo(id: PlayerID("cpu"), name: "Gizmo \(seed)", isBot: true)]
            var state = B.initialState(players: players, seed: seed)
            var hands: [PlayerID: [Bool]] = [:]
            // Every half of a regulation match: the side in the field changes pitchers each half.
            for half in 0..<(2 * B.innings) {
                if half > 0 {
                    state.half = half % 2
                    state.pitcher = B.nextPitcher(&state)
                }
                let pitcher = try XCTUnwrap(state.pitcher)
                let view = B.publicView(state)
                let left = view.pitcherThird != true
                XCTAssertEqual(left, B.pitcherThrowsLeft(state))
                hands[pitcher, default: []].append(left)
            }
            XCTAssertEqual(hands[PlayerID("me")]?.contains(true), false, "a right-handed person always pitches right")
            let cpu = try XCTUnwrap(hands[PlayerID("cpu")])
            XCTAssertEqual(cpu.count, B.innings)
            if cpu.contains(true) { matchesWithALefty += 1 }
            // The same match deals the same staff (every phone is told, none works it out).
            XCTAssertEqual(B.initialState(players: players, seed: seed).staffLefties, state.staffLefties)
        }
        // About three in four (one thrower in four is left-handed, dealt from a deck); a real share, not all.
        XCTAssertTrue((matches / 2...matches - 3).contains(matchesWithALefty),
                      "\(matchesWithALefty) of \(matches) matches saw a left-handed computer pitcher")
        // A left-handed person keeps their own hand on every turn.
        let players = [PlayerInfo(id: PlayerID("me"), name: "Me", look: AvatarLook(throwing: 1)),
                       PlayerInfo(id: PlayerID("cpu"), name: "Gizmo", isBot: true)]
        var state = B.initialState(players: players, seed: 9)
        for half in 0..<(2 * B.innings) {
            state.half = half % 2
            state.pitcher = B.nextPitcher(&state)
            if state.pitcher == PlayerID("me") { XCTAssertNil(B.publicView(state).pitcherThird) }
        }
    }

    /// The batter's phone puts the side on its swing; the host overrides whatever came, so a lefty is judged as a
    /// lefty even from a phone that never said.
    func testTheHostJudgesTheBattersSide() throws {
        var players = [PlayerInfo].sample(2)
        players[0].look = AvatarLook(bats: 1)
        var state = B.initialState(players: players, seed: 5)
        // Whoever is batting first, make them the lefty.
        let batter = try XCTUnwrap(state.batter)
        state.leftBatters = [batter]
        let pitcher = try XCTUnwrap(state.pitcher)
        _ = try B.reduce(&state, .action(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), from: pitcher))
        let pitch = try XCTUnwrap(state.pitch)
        for _ in 0..<Int(((pitch.plateTime + 0.05) * B.stepRate).rounded()) {
            _ = try B.reduce(&state, .tick(elapsed: B.dt))
        }
        _ = try B.reduce(&state, .action(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime, height: pitch.y,
                                                        x: pitch.x, kind: .swing)), from: batter))
        XCTAssertEqual(state.swing?.left, true, "the host put the batter's side on the swing")
    }

    // MARK: The rules' mirror

    /// Early pulls a right-handed batter's ball to left field and a left-handed batter's to right field; late
    /// pushes it the other way; and a pulled foul goes foul down the other line.
    func testALeftyPullsToRightField() throws {
        let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0.2, y: 0, aimX: 0.2, aimY: 0, grade: .good)
        let window = B.timingWindow(flight: pitch.flight, shape: B.swingShape(kind: .swing, power: 0.5),
                                    difficulty: .easy)
        for (late, pullSign) in [(-0.5, -1.0), (0.5, 1.0), (-0.8, -1.0), (0.8, 1.0)] {
            func ball(left: Bool) throws -> B.BattedBall {
                let swing = B.Swing(pitch: 1, time: pitch.plateTime + late * window, height: 0,
                                    x: left ? 0.2 : 0.2, kind: .swing, left: left)
                let c = try XCTUnwrap(B.contact(pitch: pitch, swing: swing, difficulty: .easy))
                XCTAssertEqual(c.left, left)
                return B.ballPreview(c, pitch: pitch, difficulty: .easy)
            }
            let righty = try ball(left: false), lefty = try ball(left: true)
            XCTAssertEqual(righty.spray.sign == .minus ? -1.0 : 1.0, pullSign, "a right-handed batter \(late)")
            XCTAssertEqual(lefty.spray, -righty.spray, accuracy: 1e-9, "mirrored at \(late)")
            XCTAssertEqual(lefty.speed, righty.speed, accuracy: 1e-9)
            XCTAssertEqual(lefty.launch, righty.launch, accuracy: 1e-9)
            XCTAssertEqual(lefty.isFoul, righty.isFoul)
        }
        // Way early: a right-handed batter's pulled foul goes down the left-field line, a lefty's down the right.
        let early = B.Swing(pitch: 1, time: pitch.plateTime - 0.85 * window, height: 0, x: 0.2, kind: .swing, left: true)
        let c = try XCTUnwrap(B.contact(pitch: pitch, swing: early, difficulty: .easy))
        let foul = B.ballPreview(c, pitch: pitch, difficulty: .easy)
        XCTAssertGreaterThan(foul.spray, B.foulAngle, "pulled foul down the right-field line")
        XCTAssertEqual(B.FoulWay.of(c, ball: foul), .pulled)
    }

    /// The spoon's handle is on the batter's side of the bowl: a ball just past the bowl on the batter's side is
    /// jammed off the handle, on the other side it is past the tip (a miss), for either hand.
    func testTheHandleIsOnTheBattersSide() throws {
        let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0, grade: .good)
        let radii = B.reachRadii(B.swingShape(kind: .swing, power: 0.5), difficulty: .easy)
        let past = radii.x * (1 + 0.5 * B.neckLength) + B.ballOverlap
        // The spoon's middle to the right of the ball: the ball is on the bowl's left.
        let right = B.Swing(pitch: 1, time: pitch.plateTime, height: 0, x: past, kind: .swing)
        let left = B.Swing(pitch: 1, time: pitch.plateTime, height: 0, x: past, kind: .swing, left: true)
        XCTAssertNotNil(B.contact(pitch: pitch, swing: right, difficulty: .easy), "right-handed: on the neck")
        XCTAssertNil(B.contact(pitch: pitch, swing: left, difficulty: .easy), "left-handed: past the tip")
        let leftMirror = B.Swing(pitch: 1, time: pitch.plateTime, height: 0, x: -past, kind: .swing, left: true)
        XCTAssertNotNil(B.contact(pitch: pitch, swing: leftMirror, difficulty: .easy), "left-handed: on the neck")
        XCTAssertEqual(SpoonBallSpoonMark.result(pitch: pitch, swing: right, difficulty: .easy),
                       SpoonBallSpoonMark.result(pitch: pitch, swing: leftMirror, difficulty: .easy))
        // The words for where the spoon was are the screen's, the same for either hand.
        XCTAssertEqual(B.swingReport(pitch: pitch, swing: right, difficulty: .easy).aim,
                       B.swingReport(pitch: pitch, swing: left, difficulty: .easy).aim)
    }

    /// The swing's wire: a right-handed swing is sent exactly as before (no new key), a left-handed one carries
    /// "l"; a view says "bl" only for a lefty.
    func testTheWireIsUnchangedForRightHanders() throws {
        let righty = B.Swing(pitch: 1, time: 1.2, height: 0.1, x: 0.2, kind: .swing)
        let json = String(decoding: try GameCoding.encode(righty), as: UTF8.self)
        XCTAssertFalse(json.contains("\"l\""), json)
        let lefty = B.Swing(pitch: 1, time: 1.2, height: 0.1, x: 0.2, kind: .swing, left: true)
        let back = try GameCoding.decode(B.Swing.self, from: GameCoding.encode(lefty))
        XCTAssertEqual(back, lefty)
        XCTAssertTrue(back.isLeft)
        var state = B.initialState(players: .sample(2), seed: 2)
        state.leftBatters = Set(state.batter.map { [$0] } ?? [])
        let view = B.publicView(state)
        XCTAssertEqual(try GameCoding.decode(B.PublicView.self, from: GameCoding.encode(view)).batsLeft, true)
    }

    // MARK: The mirrored batter

    /// A left-handed batter is the mirror of a right-handed one across the plate's middle: the feet, the hands, the
    /// whole spoon and every joint of the figure (its left and right swapped), through the stance, the load and the
    /// swing; and the spoon still meets the ring at contact.
    func testTheMirroredBatterIsAMirror() throws {
        let kind = SpoonBallPieces.Kind.tomatoes
        let mirror = SIMD3<Float>(-1, 1, 1)
        for aim in [Vec2(0.4, -0.3), Vec2(-0.9, 0.6), Vec2(0, 0)] {
            for (load, progress) in [(Float(0), nil), (1, nil), (0, Double(S.contact)), (0, 0.8)] as [(Float, Double?)] {
                let righty = S.pose(aim: Vec2(-aim.x, aim.y), kind: kind, difficulty: .easy, load: load, progress: progress)
                let lefty = S.pose(aim: aim, kind: kind, difficulty: .easy, load: load, progress: progress, left: true)
                XCTAssertEqual(lefty.feet, righty.feet * mirror)
                XCTAssertEqual(lefty.feet.x, -SpoonBallFraming.batterSpot.x - (righty.feet.x - SpoonBallFraming.batterSpot.x),
                               accuracy: 1e-5, "in the left batter's box")
                for along in [S.butt, Fig.leadGrip, S.bowlCentre, S.tip] {
                    XCTAssertLessThan(simd_distance(lefty.point(along: along), righty.point(along: along) * mirror), 1e-4)
                }
                // The bowl's face still looks at the batting camera (+z), as the right-handed one's does.
                XCTAssertEqual(lefty.rotation.z.z, righty.rotation.z.z, accuracy: 1e-5)
                // The figure: each joint of the lefty is the mirror of the righty's other side.
                let rp = Fig.pose(Fig.batting(righty, left: false)), lp = Fig.pose(Fig.batting(righty, left: true))
                func world(_ local: SIMD3<Float>, _ p: S.Pose, left: Bool) -> SIMD3<Float> {
                    let q = Fig.batterBody(p, left: left).act(local * SpoonBallProportions.figure)
                    return p.feet + q
                }
                let pairs: [(SIMD3<Float>, SIMD3<Float>)] = [
                    (lp.handRight, rp.handLeft), (lp.handLeft, rp.handRight),
                    (lp.foreRight.position, rp.foreLeft.position), (lp.upperLeft.position, rp.upperRight.position),
                    (lp.headCentre, rp.headCentre), (lp.brimTip, rp.brimTip), (lp.soleLeft, rp.soleRight),
                    (lp.chest.point([0.5, 1, 0.3]), rp.chest.point([0.5, 1, -0.3])),
                    (lp.foreLeft.point([0.2, -0.5, 0.1]), rp.foreRight.point([0.2, -0.5, -0.1])),
                ]
                for (l, r) in pairs {
                    XCTAssertLessThan(simd_distance(world(l, lefty, left: true), world(r, righty, left: false) * mirror),
                                      1e-3, "\(aim) load \(load) swing \(progress ?? -1)")
                }
                // Both hands on the handle, the lead (right) hand the bottom one, nearer the knob.
                let lead = world(lp.handRight, lefty, left: true), rear = world(lp.handLeft, lefty, left: true)
                XCTAssertLessThan(simd_distance(lead, lefty.point(along: Fig.leadGrip)), Fig.gripTolerance * SpoonBallProportions.figure)
                XCTAssertLessThan(simd_distance(rear, lefty.point(along: Fig.rearGrip)), Fig.gripTolerance * SpoonBallProportions.figure)
                // Looking out at the pitcher (-z in the world), as the right-handed one does.
                let facing = Fig.batterBody(lefty, left: true).act(lp.facing)
                XCTAssertLessThan(facing.z, -0.2)
            }
        }
        // At contact the lefty's spoon line passes through the ring at `aim` (the righty's through the mirrored one).
        let aim = Vec2(0.5, 0.2)
        let line = S.contactLine(aim: Vec2(-aim.x, aim.y), kind: kind, difficulty: .easy)
        let lefty = S.pose(aim: aim, kind: kind, difficulty: .easy, load: 0, progress: Double(S.contact), left: true)
        XCTAssertEqual(lefty.hands.x, -line.hands.x, accuracy: 1e-4)
        let ring = SpoonBallFraming.aimWorld(aim)
        let t = (ring.x - lefty.hands.x) / lefty.direction.x
        let onLine = lefty.hands + lefty.direction * t
        XCTAssertEqual(onLine.y, S.target(aim: aim).y, accuracy: 0.6 * Float(S.targetHalf(difficulty: .easy).y) + 1e-3)
    }

    /// Mirroring a pose leaves the shared rig's other games alone: a drive that doesn't ask for it poses exactly as
    /// before, and mirroring twice is the pose itself.
    func testMirroringIsOptIn() {
        var d = Fig.Drive()
        d.run = 0.6
        d.stride = 1.1
        d.glove = [1, 3, -0.5]
        let plain = Fig.pose(d)
        XCTAssertEqual(plain.mirrored.mirrored, plain)
        d.mirrored = true
        XCTAssertEqual(Fig.pose(d), plain.mirrored)
        XCTAssertNotEqual(Fig.pose(d), plain)
    }
}
