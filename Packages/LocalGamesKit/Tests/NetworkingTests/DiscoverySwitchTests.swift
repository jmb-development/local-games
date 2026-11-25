import XCTest
import GameCore
@testable import Networking

/// The start/stop rules every MultipeerConnectivity browser and advertiser goes through (`DiscoverySwitch`). The
/// real objects can't run in a test, so fakes record what was done to them and the rules are checked as invariants,
/// over hand-picked sequences and a long random one. A broken rule here is what crashed a phone in CFNetwork: an
/// object stopped and released before its clean-up ran.
@MainActor
final class DiscoverySwitchTests: XCTestCase {
    /// A stand-in browser: counts what happened to it.
    private final class Fake {
        let id: Int
        var isStarted = false
        var starts = 0
        var stops = 0
        var lastStop: TimeInterval?
        var kept = false
        init(id: Int) { self.id = id }
    }

    /// The switch, its fakes, and every rule broken along the way.
    @MainActor
    private final class Rig {
        let clock = ManualBotClock()
        var made: [Fake] = []
        var violations: [String] = []
        var sw: DiscoverySwitch<Fake>!

        init() {
            sw = DiscoverySwitch(clock: clock, hooks: .init(
                make: { [unowned self] in
                    let f = Fake(id: self.made.count)
                    self.made.append(f)
                    return f
                },
                start: { [unowned self] f in
                    if f.isStarted { self.violations.append("started #\(f.id) twice") }
                    if f.kept { self.violations.append("started #\(f.id) after it was handed off") }
                    if let stop = f.lastStop, self.clock.now - stop < DiscoverySwitch<Fake>.settle - 1e-9 {
                        self.violations.append("restarted #\(f.id) \(self.clock.now - stop) s after its stop")
                    }
                    if self.made.contains(where: { $0 !== f && $0.isStarted }) {
                        self.violations.append("two objects running at once")
                    }
                    f.isStarted = true
                    f.starts += 1
                },
                stop: { [unowned self] f in
                    if !f.isStarted { self.violations.append("stopped #\(f.id) while not running") }
                    if f.kept { self.violations.append("stopped #\(f.id) after it was handed off") }
                    f.isStarted = false
                    f.stops += 1
                    f.lastStop = self.clock.now
                },
                keep: { [unowned self] f in
                    if f.kept { self.violations.append("handed off #\(f.id) twice") }
                    if f.isStarted { self.violations.append("handed off #\(f.id) still running") }
                    f.kept = true
                }))
        }

        /// Every object that ever ran and is not the current one was handed to `keep` (never just dropped).
        func checkNothingDropped() {
            for f in made where f.starts > 0 && f !== sw.object && !f.kept {
                violations.append("#\(f.id) ran and was dropped without being kept")
            }
        }

        /// Once timers have run, the radio is doing what was last asked.
        func checkSettledState() {
            clock.advance(by: 5)
            if sw.isRetired { return }
            let running = made.filter(\.isStarted)
            if sw.wanted != sw.isOn || running.count != (sw.wanted ? 1 : 0) {
                violations.append("wanted \(sw.wanted) but \(running.count) running (isOn \(sw.isOn))")
            }
        }
    }

    func testOffAndOnReusesOneObjectAndRestsBetween() {
        let rig = Rig()
        rig.sw.turnOn()
        rig.sw.turnOff()
        rig.sw.turnOn()
        XCTAssertFalse(rig.sw.isOn, "a start right after a stop waits")
        rig.clock.advance(by: DiscoverySwitch<Fake>.settle)
        XCTAssertTrue(rig.sw.isOn)
        XCTAssertEqual(rig.made.count, 1, "the same object, stopped and started")
        XCTAssertEqual(rig.violations, [])
    }

    func testOffStopsAtOnceAndCancelsAWaitingStart() {
        let rig = Rig()
        rig.sw.turnOn()
        rig.sw.turnOff()
        rig.sw.turnOn()      // waits out the rest
        rig.sw.turnOff()     // and is called off
        rig.clock.advance(by: 5)
        XCTAssertFalse(rig.sw.isOn)
        XCTAssertEqual(rig.made[0].starts, 1)
        XCTAssertEqual(rig.violations, [])
    }

    func testRestartKeepsTheOldObjectAndFoldsABurstIntoOne() {
        let rig = Rig()
        rig.sw.turnOn()
        for _ in 0..<10 { rig.sw.restart() }   // e.g. back in the foreground, a verdict change and an error at once
        XCTAssertEqual(rig.made.count, 2, "one fresh object now")
        XCTAssertTrue(rig.made[0].kept, "the old one is kept for its clean-up, not dropped")
        rig.clock.advance(by: 5)
        XCTAssertEqual(rig.made.count, 3, "and one more for the whole burst that followed")
        XCTAssertTrue(rig.sw.isOn)
        rig.checkNothingDropped()
        XCTAssertEqual(rig.violations, [])
    }

    func testRetireStopsOnceAndKeeps() {
        let rig = Rig()
        rig.sw.turnOn()
        rig.sw.turnOff()      // `stopAfterFlushing()` ...
        rig.sw.retire()       // ... then `stop()`: no second stop
        rig.sw.retire()
        rig.sw.turnOn()
        rig.sw.restart()
        rig.clock.advance(by: 5)
        XCTAssertEqual(rig.made.count, 1)
        XCTAssertEqual(rig.made[0].stops, 1)
        XCTAssertTrue(rig.made[0].kept)
        XCTAssertNil(rig.sw.currentObject(), "nothing more after retiring")
        XCTAssertEqual(rig.violations, [])
    }

    func testRestartWhileOffMakesAFreshObjectWithoutStartingIt() {
        let rig = Rig()
        rig.sw.turnOn()
        rig.sw.turnOff()
        rig.sw.restart()
        XCTAssertFalse(rig.sw.isOn, "a host quiet on purpose stays quiet after the background")
        rig.sw.turnOn()
        XCTAssertTrue(rig.sw.isOn, "a fresh object needs no rest")
        rig.checkNothingDropped()
        XCTAssertEqual(rig.violations, [])
    }

    /// Thousands of random calls and time steps, as the app could make them in any order: the rules always hold.
    func testRandomCallsNeverBreakTheRules() {
        var rng = SplitMix64(seed: 0x5EED)
        for round in 0..<40 {
            let rig = Rig()
            for _ in 0..<150 {
                switch rng.next() % 9 {
                case 0, 1: rig.sw.turnOn()
                case 2, 3: rig.sw.turnOff()
                case 4: rig.sw.restart()
                case 5: _ = rig.sw.currentObject()
                case 6: if rng.next() % 20 == 0 { rig.sw.retire() }
                default: rig.clock.advance(by: Double(rng.next() % 800) / 1000)
                }
                rig.checkNothingDropped()
            }
            rig.checkSettledState()
            rig.sw.retire()
            rig.checkNothingDropped()
            XCTAssertTrue(rig.made.allSatisfy { !$0.isStarted }, "round \(round): everything stopped after retire")
            XCTAssertEqual(rig.violations, [], "round \(round)")
            if !rig.violations.isEmpty { return }
        }
    }
}

/// A tiny seeded generator, so a failure repeats.
private struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
