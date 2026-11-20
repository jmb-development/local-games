import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// Phones in step without version bumps: the circuit travels with the race, flying items blend between snapshots,
/// hits are announced by name, and an item tap right after a race screen is rebuilt still fires.
final class RaceSyncTests: XCTestCase {
    private func step(_ s: inout Racing.State, _ count: Int = 1) throws {
        for _ in 0..<count { _ = try Racing.reduce(&s, .tick(elapsed: Racing.dt)) }
    }

    // MARK: Circuit on the wire

    func testCircuitRoundTripsThroughTheWireAndBuildsTheIdenticalTrack() throws {
        for id: RaceTrackID in [.classic(0), .classic(7), .generated(seed: 42)] {
            let circuit = RaceCircuit.local(id)
            var assembler = RaceCircuitAssembler()
            var received: RaceCircuit?
            // Out of order, with a repeat, each through the JSON coder like a real snapshot.
            for chunk in Array(circuit.chunks.reversed()) + [circuit.chunks[0]] {
                let data = try GameCoding.encode(chunk)
                XCTAssertLessThan(data.count, 300, "\(id): every piece is small")
                if let done = assembler.add(try GameCoding.decode(RaceCircuit.Chunk.self, from: data)) {
                    XCTAssertNil(received, "completed once")
                    received = done
                }
            }
            let got = try XCTUnwrap(received, "\(id)")
            XCTAssertEqual(got, circuit)
            XCTAssertEqual(got.key, circuit.key)
            let hostCourse = RaceCourse(circuit: circuit), clientCourse = RaceCourse(circuit: got)
            XCTAssertEqual(clientCourse.track, hostCourse.track, "\(id): bit-identical road")
            XCTAssertEqual(clientCourse.pads, hostCourse.pads)
            XCTAssertEqual(clientCourse.boxes, hostCourse.boxes)
            XCTAssertEqual(got.name, RaceTracks.info(id).name)
            // The host's state round-trips too.
            XCTAssertEqual(try GameCoding.decode(RaceCircuit.self, from: GameCoding.encode(circuit)), circuit)
            // The race's course is this circuit's course, and the pads and boxes are where the host placed them.
            XCTAssertEqual(RaceCourse.course(id).track, hostCourse.track)
            XCTAssertEqual(RaceCourse(id: id, track: hostCourse.track).pads, hostCourse.pads)
        }
        // Pieces of two different circuits are never mixed, and a corrupt set is rejected.
        var mixed = RaceCircuitAssembler()
        let a = RaceCircuit.local(1).chunks, b = RaceCircuit.local(2).chunks
        for chunk in a.dropLast() { XCTAssertNil(mixed.add(chunk)) }
        XCTAssertNil(mixed.add(b[0]))
        XCTAssertNil(mixed.add(a[a.count - 1]), "a's set was dropped when b's piece arrived")
        var broken = a
        broken[2].data?[0] += 10
        XCTAssertNil(RaceCircuit(chunks: broken), "fails its checksum")
    }

    /// A host whose circuit differs from the client's own build of the same track id (another app version): the
    /// client ends up drawing and predicting on exactly the host's road, not its own.
    func testClientRacesOnTheHostsCircuitNotItsOwnBuild() throws {
        let id: RaceTrackID = .classic(3)
        let local = RaceCircuit.local(id)
        addTeardownBlock { RaceCircuit.remember(RaceCircuit.local(id)) }   // leave the shared store as found
        let host = RaceCircuit(id: id, name: "Sink-Side Circuit Mk II", symbol: local.symbol,
                               difficulty: local.difficulty, theme: local.theme, halfWidth: local.halfWidth + 10,
                               points: local.points.map { $0 + Vec2(5, -3) }, pads: local.pads, boxes: local.boxes)
        XCTAssertNotEqual(host.key, local.key)
        var state = quickState(players: 2, seed: 3)
        state.circuit = host
        let me = state.racers[0].id
        let client = RaceClient(me: me)
        var time = 0.0
        func deliver() throws {
            let wire = try GameCoding.decode(Racing.PublicView.self, from: GameCoding.encode(Racing.publicView(state)))
            client.receive(wire, at: time)
            time += Racing.dt
        }
        try deliver()
        XCTAssertEqual(client.circuit, local, "its own build stands in until the host's arrives")
        for _ in 0..<host.chunks.count {
            try step(&state)
            try deliver()
        }
        XCTAssertTrue(client.hasHostCircuit)
        XCTAssertEqual(client.circuit, host)
        let hostCourse = RaceCourse.course(for: host)
        XCTAssertEqual(client.track, hostCourse.track)
        XCTAssertNotEqual(client.track, RaceCourse.course(id).track)
        XCTAssertEqual(client.course?.pads, hostCourse.pads)
        XCTAssertEqual(client.course?.boxes, hostCourse.boxes)
        XCTAssertEqual(client.frame(at: time)?.circuit, host, "the views draw the host's circuit")
        // A race screen rebuilt mid-race has the host's circuit at once.
        let rebuilt = RaceClient(me: me)
        var quiet = Racing.publicView(state)
        quiet.circuit = nil
        rebuilt.receive(quiet, at: time)
        XCTAssertEqual(rebuilt.circuit, host)
        XCTAssertTrue(rebuilt.hasHostCircuit)
    }

    func testCircuitPiecesKeepComingDuringTheRace() throws {
        var state = quickState(players: 2, seed: 8)
        let count = state.circuit.chunks.count
        var seen = Set<Int>()
        try step(&state, Racing.countdownSteps + 1)
        XCTAssertEqual(state.phase, .racing)
        for _ in 0..<(count * Racing.circuitStride * 2) {
            if let chunk = Racing.publicView(state).circuit { seen.insert(chunk.index) }
            try step(&state)
        }
        XCTAssertEqual(seen.count, count, "every piece goes round while racing, for late joiners")
    }

    // MARK: Interpolation

    func testShotsBlendBetweenSnapshotsWhileTheyLineUpAndMarblesNeverDo() {
        func view(shots: [Racing.ShotView]?, traps: [Racing.TrapView]?) -> Racing.PublicView {
            var v = Racing.PublicView(tick: 1, phase: .racing, countdown: 0, raceTime: 0, trackID: 0, laps: 3,
                                      closing: nil, cars: [])
            v.shots = shots
            v.traps = traps
            return v
        }
        func cork(_ x: Double, heading: Double = 0) -> Racing.ShotView {
            Racing.ShotView(x: x, y: 0, heading: heading, kind: .cork, landsIn: nil)
        }
        let syrup = Racing.ShotView(x: 50, y: 50, heading: 0, kind: .syrup, landsIn: 10)
        let a = view(shots: [cork(0), syrup], traps: [Racing.TrapView(x: 0, y: 0)])
        let b = view(shots: [cork(20, heading: 0.2), syrup], traps: [Racing.TrapView(x: 4, y: 2)])
        let mid = RaceInterpolation.interpolate(a, b, 0.5)
        XCTAssertEqual(mid.shots?[0].x ?? 0, 10, accuracy: 1e-9)
        XCTAssertEqual(mid.shots?[0].heading ?? 0, 0.1, accuracy: 1e-9)
        XCTAssertEqual(mid.shots?[1], syrup)
        // Marbles never move: a different list (the oldest rolled away) must not slide one marble onto another.
        XCTAssertEqual(mid.traps, [Racing.TrapView(x: 4, y: 2)])
        // A cork that hit something changes the list: nothing is blended across that.
        let after = RaceInterpolation.interpolate(a, view(shots: [syrup], traps: nil), 0.5)
        XCTAssertEqual(after.shots, [syrup])
        XCTAssertNil(after.traps)
        let swapped = RaceInterpolation.interpolate(a, view(shots: [syrup, cork(20)], traps: nil), 0.5)
        XCTAssertEqual(swapped.shots?[1].x, 20, "kinds don't line up: shown as sent")
    }

    // MARK: Hit announcements

    func testHitsAreAnnouncedByNameWithTheShooter() throws {
        var s = makeState(players: 3, trackID: 6)
        let (ava, ben, cleo) = (s.racers[0].id, s.racers[1].id, s.racers[2].id)
        var effects: [GameEffect] = []
        XCTAssertTrue(RaceItems.hit(1, in: &s, by: 0, kind: .cork, effects: &effects))
        let view = Racing.publicView(s)
        let hit = try XCTUnwrap(view.hits?.last)
        XCTAssertEqual(hit.by, ava)
        XCTAssertEqual(hit.to, ben)
        func text(_ h: Racing.HitView) -> String { Racing.hitText(h) { s.names[$0] } }
        XCTAssertEqual(text(hit), "Ava corked Ben")
        XCTAssertFalse(text(hit).contains(ava.rawValue), "names, never ids")
        // Through the wire too.
        let wire = try GameCoding.decode(Racing.PublicView.self, from: GameCoding.encode(view))
        XCTAssertEqual(wire.hits, view.hits)

        s.racers[0].shield = 100
        XCTAssertFalse(RaceItems.hit(0, in: &s, by: 2, kind: .marble, effects: &effects))
        let blocked = try XCTUnwrap(Racing.publicView(s).hits?.last)
        XCTAssertTrue(blocked.wasBlocked)
        XCTAssertEqual(blocked.by, cleo)
        XCTAssertEqual(text(blocked), "Ava's shield stopped Cleo's marble")
        XCTAssertEqual(text(Racing.HitView(id: 9, by: cleo, to: ben, kind: .marble)), "Ben hit Cleo's marble")
        XCTAssertEqual(text(Racing.HitView(id: 9, by: ben, to: ben, kind: .marble)), "Ben hit their own marble")
        XCTAssertEqual(text(Racing.HitView(id: 9, by: cleo, to: ava, kind: .syrup)), "Cleo syruped Ava")
        XCTAssertEqual(text(Racing.HitView(id: 9, by: nil, to: ava, kind: .cork)), "Ava got hit")
        XCTAssertEqual(Set(Racing.publicView(s).hits?.map(\.id) ?? []).count, 2, "each hit has its own number")

        // Hits stay in the snapshot for a moment (a lost packet can't lose one), then go.
        try step(&s, Racing.hitEventSteps - 1)
        XCTAssertNotNil(Racing.publicView(s).hits)
        try step(&s)
        XCTAssertNil(Racing.publicView(s).hits)
    }

    func testACorkInFlightRecordsWhoFiredIt() throws {
        var s = makeState(players: 2, trackID: 6)
        let track = RaceCourse.course(for: s.circuit).track
        let target = s.racers[1].car.position
        let proj = track.closestPoint(to: target)
        let lateral = RaceItems.signedLateral(target, proj: proj, track: track)
        s.shots = [RaceShot(kind: .cork, owner: s.racers[0].seat, age: 30, distance: proj.distanceAlong - 2,
                            lateral: lateral, speed: 30, position: target, heading: 0)]
        try step(&s)
        XCTAssertTrue(s.shots.isEmpty, "the cork hit")
        let hit = try XCTUnwrap(Racing.publicView(s).hits?.last)
        XCTAssertEqual(hit.by, s.racers[0].id)
        XCTAssertEqual(hit.to, s.racers[1].id)
        XCTAssertEqual(Racing.hitText(hit) { s.names[$0] }, "Ava corked Ben")
    }

    // MARK: Item presses across a rebuilt race screen

    func testItemTapRightAfterARebuiltRaceScreenIsNotLost() throws {
        var s = makeState(players: 2, trackID: 6)
        let me = s.racers[0].id
        // The old race screen had pressed 5 times and numbered its inputs up to 300.
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 300, uses: 5), from: me))
        try step(&s)
        s.racers[0].item = .pepperPuff
        // The rebuilt screen: a tap before it has heard from the host.
        let client = RaceClient(me: me)
        client.useItem()
        let first = try XCTUnwrap(client.action(for: CarInput(steer: 0, throttle: 1), at: 0))
        guard case let .input(_, _, seq, uses, _) = first else { return XCTFail() }
        XCTAssertEqual(seq, 1, "numbering restarted")
        XCTAssertNil(uses, "no count until it knows the host's")
        _ = try Racing.reduce(&s, .action(first, from: me))
        XCTAssertEqual(s.racers[0].usesSeen, 5, "nothing reset")
        client.receive(Racing.privateView(s, for: me), at: 0.03)
        let second = try XCTUnwrap(client.action(for: CarInput(steer: 0, throttle: 1), at: 0.04), "sent at once")
        guard case let .input(_, _, _, caughtUp, _) = second else { return XCTFail() }
        XCTAssertEqual(caughtUp, 6, "the host's 5 plus the tap")
        _ = try Racing.reduce(&s, .action(second, from: me))
        try step(&s)
        XCTAssertNil(s.racers[0].item, "the tap fired")
        XCTAssertGreaterThan(s.racers[0].kart.boost, 0)

        // A count above the host's always fires, even on the input that restarts the numbering.
        s.racers[0].item = .jellyShield
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 400, uses: 6), from: me))
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 1, uses: 7), from: me))
        try step(&s)
        XCTAssertNil(s.racers[0].item)
        XCTAssertGreaterThan(s.racers[0].shield, 0)
    }
}
