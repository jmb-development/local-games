import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// Stove burners: placed in pairs on every circuit, lit on the race clock in turns, and a kart in a lit flame spins.
final class RaceBurnerTests: XCTestCase {
    /// A pair of burners placed the way a circuit with them would get them (on the Breakfast Table's road).
    private func course() -> RaceCourse {
        let track = RaceCourse.course(for: RaceCircuit.local(.classic(0))).track
        return RaceCourse(track: track, features: RaceFeatures.place([.burners], track: track, pads: [], boxes: [], seed: 1))
    }

    private func burners() -> [CourseFeature] { course().obstacles.filter { $0.kind == .burner } }

    func testAPairOfBurnersGoesOneInEachLaneWithAClearLaneBeside() {
        let pair = burners()
        XCTAssertEqual(pair.count, 2)
        XCTAssertEqual(pair[0].lateral, -pair[1].lateral, "one each side")
        XCTAssertEqual(abs(pair[0].lateral), RaceFeatures.laneLateral)
        XCTAssertEqual(pair[1].distance - pair[0].distance, RaceFeatures.burnerGap, accuracy: 0.2)
        // Past each burner there is more than a kart's width of road on the other side.
        XCTAssertGreaterThan(RaceTracks.halfWidth + RaceFeatures.laneLateral - RaceBurner.reach, 60)
    }

    func testNoClassicCircuitHasBurnersYet() {
        for i in 0..<RaceTracks.count {
            XCTAssertFalse(RaceCourse.course(for: RaceCircuit.local(.classic(i))).obstacles.contains { $0.kind == .burner })
        }
    }

    func testBurnersGlowThenLightAndTheTwoSidesTakeTurns() {
        let pair = burners()
        XCTAssertEqual(pair.count, 2)
        var litTogether = 0, litSteps = [0, 0], warmBeforeLit = true
        for step in 0..<(3 * RaceBurner.cycleSteps) {
            let phases = pair.map { RaceBurner.phase($0, step: step) }
            if phases.allSatisfy({ $0 == .lit }) { litTogether += 1 }
            for k in 0..<2 where phases[k] == .lit {
                litSteps[k] += 1
                // The step before the flame is either flame or the glow.
                let before = RaceBurner.phase(pair[k], step: step - 1)
                if before == .off { warmBeforeLit = false }
            }
        }
        XCTAssertEqual(litTogether, 0, "one side is always clear")
        XCTAssertEqual(litSteps, [3 * RaceBurner.litSteps, 3 * RaceBurner.litSteps])
        XCTAssertTrue(warmBeforeLit, "every flame is warned of by the glow")
        // The views' smooth clock agrees with the host's steps.
        for step in stride(from: 1, to: 2 * RaceBurner.cycleSteps, by: 7) {
            for f in pair {
                XCTAssertEqual(RaceBurner.look(f, raceTime: (Double(step) * Racing.dt * 100).rounded() / 100).phase,
                               RaceBurner.phase(f, step: step), "step \(step)")
            }
        }
        XCTAssertEqual(RaceBurner.look(pair[0], raceTime: 0).phase, .off, "dark on the grid")
    }

    func testAKartInALitFlameSpinsOutButAShieldTakesIt() throws {
        let players = (0..<3).map { PlayerInfo(id: PlayerID("p\($0)"), name: "P\($0)", colorIndex: $0) }
        var s = Racing.initialState(players: players, seed: 9)
        Racing.startRace(&s, on: .classic(0))
        s.phase = .racing
        let stove = course()
        let burner = try XCTUnwrap(stove.obstacles.first { $0.kind == .burner })
        let litStep = try XCTUnwrap((0..<RaceBurner.cycleSteps).first { RaceBurner.phase(burner, step: $0) == .lit })
        s.raceSteps = litStep
        for i in 0..<3 {
            s.racers[i].car = CarState(position: burner.center, heading: burner.heading, speed: 200)
        }
        s.racers[1].shield = 100
        s.racers[2].car.position = burner.center + Vec2(angle: burner.heading).perpendicular * 60   // the clear lane
        var effects: [GameEffect] = []
        RaceSimulation.burn(&s, course: stove, effects: &effects)
        XCTAssertEqual(s.racers[0].kart.spin, RaceKart.spinSteps, "burnt")
        XCTAssertEqual(s.racers[1].kart.spin, 0, "the shield took it")
        XCTAssertEqual(s.racers[1].shield, 0)
        XCTAssertEqual(s.racers[2].kart.spin, 0, "the other lane is clear")
        // Sitting in the same flame, the shielded kart isn't caught again, and the burnt one isn't spun a second
        // time when its spin-out ends.
        for _ in 1..<RaceBurner.litSteps {
            s.raceSteps += 1
            s.racers[0].kart.spin = max(0, s.racers[0].kart.spin - 1)
            RaceSimulation.burn(&s, course: stove, effects: &effects)
            XCTAssertEqual(s.racers[1].kart.spin, 0, "one flame, one hit")
        }
        XCTAssertEqual(s.racers[0].kart.spin, 0, "not burnt again in the same flame")
        // Unlit, nothing happens.
        let darkStep = try XCTUnwrap((0..<RaceBurner.cycleSteps).first { RaceBurner.phase(burner, step: $0) == .off })
        s.raceSteps = darkStep
        s.racers[2].car.position = burner.center
        RaceSimulation.burn(&s, course: stove, effects: &effects)
        XCTAssertEqual(s.racers[2].kart.spin, 0)
    }
}
