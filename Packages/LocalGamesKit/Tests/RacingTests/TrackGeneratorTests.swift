import XCTest
import GameCore
import RealtimeKit
@testable import Racing
import Networking

/// The procedural circuit generator: determinism, the layout constraints over many seeds, and drivability.
final class TrackGeneratorTests: XCTestCase {
    /// Seeds spread over the whole `UInt32` range (match seeds are random 32-bit values).
    static func seeds(_ count: Int, salt: UInt32 = 0) -> [UInt32] {
        (0..<UInt32(count)).map { ($0 &* 2_654_435_761) ^ salt }
    }

    // MARK: Determinism

    func testSameSeedGivesIdenticalPoints() {
        for seed in Self.seeds(20) {
            let a = TrackGenerator.generate(seed: seed), b = TrackGenerator.generate(seed: seed)
            XCTAssertEqual(a.points, b.points, "seed \(seed)")
            XCTAssertEqual(a.attempts, b.attempts)
            let fresh = RaceTracks.generatedInfo(seed: seed)
            XCTAssertEqual(fresh.track, RaceTracks.track(.generated(seed: seed)))
            XCTAssertEqual(fresh.name, RaceTracks.info(.generated(seed: seed)).name)
        }
        XCTAssertNotEqual(TrackGenerator.generate(seed: 1).points, TrackGenerator.generate(seed: 2).points)
    }

    /// A fixed seed keeps producing the same circuit, so an app update can't silently change existing layouts
    /// (and every device, which runs only `+ - * /` and square roots, agrees with this machine).
    func testGeneratorOutputIsPinned() {
        let points = TrackGenerator.generate(seed: 12345).points
        let checksum = points.enumerated().reduce(0.0) { $0 + ($1.element.x * 3 + $1.element.y) * Double($1.offset % 7 + 1) }
        print("Generator pin: seed 12345 -> \(points.count) points, checksum \(checksum)")
        XCTAssertEqual(points.count, Self.pinnedCount)
        XCTAssertEqual(checksum, Self.pinnedChecksum, accuracy: 1e-6)
    }

    static let pinnedCount = 209
    static let pinnedChecksum = 3163.4116437087796

    func testFallbackIsAValidCircuit() {
        XCTAssertEqual(TrackGenerator.violations(of: TrackGenerator.fallback(seed: 0)), [])
    }

    func testDeterministicTrigMatchesTheMathsLibrary() {
        var x = -40.0
        while x < 40 {
            let (s, c) = DeterministicTrig.sinCos(x)
            XCTAssertEqual(s, sin(x), accuracy: 1e-12, "sin \(x)")
            XCTAssertEqual(c, cos(x), accuracy: 1e-12, "cos \(x)")
            x += 0.0137
        }
    }

    // MARK: Constraints

    /// 600 seeds: every circuit meets every constraint on the first few tries, never needs the fallback, and the
    /// set as a whole has variety (both directions, hairpins, chicanes, a spread of difficulty).
    func testConstraintsHoldOverManySeeds() {
        var attempts: [Int] = []
        var hairpinTracks = 0, chicaneTracks = 0, clockwise = 0
        var difficulties: [Double] = []
        var lengths: [Double] = []
        var names = Set<String>()
        for seed in Self.seeds(600) {
            let out = TrackGenerator.generate(seed: seed)
            XCTAssertFalse(out.usedFallback, "seed \(seed)")
            attempts.append(out.attempts)
            let pts = out.points
            XCTAssertEqual(TrackGenerator.violations(of: pts), [], "seed \(seed)")
            XCTAssertGreaterThanOrEqual(TrackGenerator.closestApproach(pts), TrackGenerator.separation, "seed \(seed)")
            XCTAssertGreaterThanOrEqual(TrackGenerator.minimumRadius(pts), TrackGenerator.minRadius, "seed \(seed)")
            let info = RaceTracks.generatedInfo(seed: seed)
            let track = info.track
            XCTAssertTrue(TrackGenerator.lengthRange.contains(track.length), "seed \(seed)")
            XCTAssertTrue(pts.allSatisfy(\.isFinite))
            for i in 0..<track.centerline.segmentCount {
                let (a, b) = track.centerline.segment(i)
                XCTAssertGreaterThan(a.distance(to: b), 5, "seed \(seed) segment \(i)")
            }
            XCTAssertLessThanOrEqual(info.stats.hairpins, TrackGenerator.maxHairpins)
            XCTAssertGreaterThanOrEqual(info.stats.longestStraight, TrackGenerator.minLongestStraight, "seed \(seed)")
            XCTAssertFalse(info.name.isEmpty)
            if info.stats.hairpins > 0 { hairpinTracks += 1 }
            if info.stats.chicanes > 0 { chicaneTracks += 1 }
            if signedArea(pts) > 0 { clockwise += 1 }
            difficulties.append(info.stats.difficulty)
            lengths.append(track.length)
            names.insert(info.name)
        }
        let mean = Double(attempts.reduce(0, +)) / Double(attempts.count)
        print(String(format: "Generator: mean %.1f attempts, max %d; %d with hairpins, %d with chicanes, %d clockwise; " +
                     "%d distinct names; length %.0f-%.0f", mean, attempts.max()!, hairpinTracks, chicaneTracks,
                     clockwise, names.count, lengths.min()!, lengths.max()!))
        let easy = difficulties.filter { $0 < TrackStats.mediumFrom }.count
        let hard = difficulties.filter { $0 >= TrackStats.trickyFrom }.count
        print("Difficulty: \(easy) easy, \(difficulties.count - easy - hard) medium, \(hard) tricky")
        XCTAssertLessThan(mean, 3, "a few retries are fine: one is about 0.1 ms in release")
        XCTAssertGreaterThan(hairpinTracks, 30)
        XCTAssertGreaterThan(chicaneTracks, 100)
        XCTAssertTrue((150...450).contains(clockwise))
        XCTAssertGreaterThan(names.count, 450)
        XCTAssertGreaterThan(easy, 30)
        XCTAssertGreaterThan(hard, 30)
    }

    /// The same layout checks the classics pass, on a sample of generated circuits: the grid fits behind the line
    /// on the road, and lap progress runs smoothly all the way round with the host's windowed projection.
    func testGridAndProgressOnGeneratedTracks() {
        for seed in Self.seeds(40, salt: 99) {
            let info = RaceTracks.info(.generated(seed: seed))
            let track = info.track
            let poses = (0..<Racing.info.maxPlayers).map { RaceGrid.pose(slot: $0, track: track) }
            for (i, pose) in poses.enumerated() {
                XCTAssertTrue(track.isInside(pose.position, halfWidth: track.halfWidth - RacePhysics.carRadius),
                              "\(info.name) slot \(i)")
                XCTAssertGreaterThan(track.progress(of: pose.position), 0.9, "\(info.name) slot \(i)")
                for j in 0..<i {
                    XCTAssertGreaterThan(pose.position.distance(to: poses[j].position), RacePhysics.carRadius * 2 + 4)
                }
            }
            var segment: Int?
            var last = -1.0, total = 0.0, d = 1.0
            while d < track.length - 1 {
                let proj = RacePhysics.project(track.point(atDistance: d), track: track, segment: segment)
                segment = proj.segmentIndex
                let p = track.progress(atDistance: proj.distanceAlong)
                XCTAssertGreaterThan(p, last, "\(info.name) at \(d)")
                if last >= 0 { total += Track.progressDelta(from: last, to: p) }
                last = p
                d += 13
            }
            XCTAssertEqual(total, 1, accuracy: 0.01, info.name)
        }
    }

    // MARK: Ids, selection and coding

    func testTrackIDWireValues() throws {
        let ids: [RaceTrackID] = [0, 1, 2, .generated(seed: 0), .generated(seed: 7), .generated(seed: .max)]
        for id in ids {
            XCTAssertEqual(RaceTrackID(wireValue: id.wireValue), id)
            let data = try JSONEncoder().encode(id)
            XCTAssertEqual(try JSONDecoder().decode(RaceTrackID.self, from: data), id)
        }
        XCTAssertEqual(RaceTrackID.classic(1).wireValue, 1)
        XCTAssertEqual(RaceTrackID.generated(seed: 0).wireValue, -1)
        XCTAssertEqual(RaceTrackID.classic(RaceTracks.count + 1).wireValue, 1, "out-of-range classics wrap")
        XCTAssertEqual(RaceTrackID(wireValue: Int.min), .generated(seed: .max), "any integer decodes")
        XCTAssertEqual(RaceTracks.info(RaceTrackID.classic(RaceTracks.count + 2)).id, 2)
    }

    func testStateAndViewRoundTripWithAGeneratedTrack() throws {
        let seed = Self.matchSeeds(generated: 1)[0]
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: seed)
        XCTAssertTrue(sim.state.trackID.isGenerated)
        try sim.skipCountdown()
        try sim.autodrive(maxSteps: 60)
        let state = try GameCoding.decode(Racing.State.self, from: GameCoding.encode(sim.state))
        XCTAssertEqual(state, sim.state)
        let view = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(Racing.PublicView.self, from: GameCoding.encode(view)), view)
        let json = try XCTUnwrap(String(data: GameCoding.encode(view), encoding: .utf8))
        XCTAssertTrue(json.contains("\"tr\":\(view.trackID.wireValue)"), json)
    }

    func testMatchesMixClassicAndGeneratedTracks() {
        let picks = (1...400).map { Racing.initialState(players: .sample(2), seed: UInt64($0)).trackID }
        let classics = picks.filter { !$0.isGenerated }
        XCTAssertEqual(Set(classics), Set(RaceTracks.all.map(\.id)), "every classic comes up")
        XCTAssertTrue((160...240).contains(classics.count), "about half the races on a classic: \(classics.count)")
        let generated = picks.filter(\.isGenerated)
        XCTAssertGreaterThan(Set(generated).count, generated.count - 2, "generated circuits rarely repeat")
    }

    func testCacheIsBounded() {
        let cache = TrackCache<Int>(capacity: 3)
        var builds = 0
        for s in [1, 2, 3, 1, 4, 1, 2] as [UInt32] {
            _ = cache.value(for: .generated(seed: s)) { builds += 1; return Int(s) }
        }
        // 1, 2, 3 built; 1 hit; 4 built (evicts 2); 1 hit; 2 rebuilt (evicts 3).
        XCTAssertEqual(builds, 5)
        XCTAssertEqual(cache.value(for: .generated(seed: 4)) { -1 }, 4)
        XCTAssertEqual(cache.value(for: .generated(seed: 3)) { -1 }, -1, "evicted")
    }

    // MARK: Drivability

    /// Match seeds whose race is on a generated circuit (the first `generated` of them).
    static func matchSeeds(generated count: Int) -> [UInt64] {
        var out: [UInt64] = []
        var seed: UInt64 = 1
        while out.count < count {
            if Racing.initialState(players: .sample(1), seed: seed).trackID.isGenerated { out.append(seed) }
            seed += 1
        }
        return out
    }

    /// 30 generated circuits at three skills: the computer driver always finishes, never sends a rejected input,
    /// gets faster with skill and lands in a sensible time range.
    @MainActor
    func testComputerDriversFinishEveryGeneratedTrack() async throws {
        let skills: [BotSkill] = [0, 0.5, 1].map { BotSkill(level: $0) }
        var table = "seed        track                         len  bends  r_min diff   skill 0   0.5     1"
        var means = [Double](repeating: 0, count: skills.count)
        let seeds = Self.matchSeeds(generated: 30)
        for seed in seeds {
            var times: [Double] = []
            var laps = 3.0
            var info: RaceTrackInfo?
            for skill in skills {
                let arena = BotArena<Racing>(skills: [skill], seed: seed)
                info = RaceTracks.info(arena.state.trackID)
                laps = Double(arena.state.laps)
                let name = "\(info!.name) at \(skill)"
                _ = try XCTUnwrap(arena.run(timeLimit: 400), name)
                XCTAssertTrue(arena.rejections.isEmpty, "\(name): \(arena.rejections)")
                let total = try XCTUnwrap(arena.state.racers[0].finishTime, "\(name) did not finish")
                times.append(total)
            }
            for k in times.indices { means[k] += times[k] / Double(seeds.count) }
            let i = try XCTUnwrap(info)
            XCTAssertLessThan(times[2], times[0], i.name)
            XCTAssertLessThan(times[2], laps * RaceLine.line(i.id).idealLapTime * 1.3, i.name)
            // 50 to 120 s over three laps, scaled to this track's laps.
            XCTAssertTrue((50...120).contains(times[1] * 3 / laps), "\(i.name) at 0.5: \(times[1]) over \(laps) laps")
            table += "\n" + "\(seed)".padding(toLength: 12, withPad: " ", startingAt: 0)
                + i.name.padding(toLength: 29, withPad: " ", startingAt: 0)
                + String(format: "%5.0f  %3d   %5.0f %4.2f   %6.1f %6.1f %6.1f", i.track.length, i.stats.corners,
                         i.stats.minRadius, i.stats.difficulty, times[0], times[1], times[2])
        }
        print("Bots on generated circuits (3-lap race time, s):\n" + table)
        print("Mean by skill: " + means.map { String(format: "%.1f", $0) }.joined(separator: ", "))
    }

    /// Example circuits for the report.
    func testPrintExamples() {
        for info in RaceTracks.all {
            print(Self.describe(info))
        }
        for seed in [1, 42, 2024, 12345, 777_777, 3_000_000_000] as [UInt32] {
            print("seed \(seed): " + Self.describe(RaceTracks.info(.generated(seed: seed))))
        }
    }

    static func describe(_ info: RaceTrackInfo) -> String {
        let s = info.stats
        return String(format: "%@ - length %.0f, %d bends (%d hairpins, %d chicanes, %d sweepers), %d straights " +
                      "(longest %.0f), min radius %.0f, difficulty %.2f (%@)",
                      info.name as NSString, s.length, s.corners, s.hairpins, s.chicanes, s.sweepers, s.straights,
                      s.longestStraight, s.minRadius, s.difficulty, s.difficultyLabel as NSString)
    }

    private func signedArea(_ pts: [Vec2]) -> Double {
        var a = 0.0
        for i in pts.indices { a += pts[i].cross(pts[(i + 1) % pts.count]) }
        return a / 2
    }
}
