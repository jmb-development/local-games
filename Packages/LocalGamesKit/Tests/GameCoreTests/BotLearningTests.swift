import XCTest
@testable import GameCore

/// The math behind computer players learning people's habits.
final class BotLearningTests: XCTestCase {
    /// A tiny habits value for the generic helpers.
    struct Coin: PlayerHabits {
        var heads = HabitRate()
        var size = HabitMean()
        init() {}
        func scaled(by f: Double) -> Coin { var c = self; c.heads = heads.scaled(by: f); c.size = size.scaled(by: f); return c }
        func adding(_ o: Coin) -> Coin { var c = self; c.heads = heads + o.heads; c.size = size + o.size; return c }
        var evidence: Double { heads.trials + size.weight }
    }

    func testRateSmoothingStartsAtThePriorAndConverges() {
        var r = HabitRate()
        XCTAssertEqual(r.estimate(prior: 0.3, strength: 5), 0.3, accuracy: 1e-12)
        XCTAssertNil(r.raw)
        r.record(true)
        // One bluff barely moves it: (1 + 0.3*5) / (1 + 5).
        XCTAssertEqual(r.estimate(prior: 0.3, strength: 5), 2.5 / 6, accuracy: 1e-12)
        for _ in 0..<99 { r.record(true) }
        XCTAssertGreaterThan(r.estimate(prior: 0.3, strength: 5), 0.96)
        XCTAssertEqual(r.raw, 1)
        // Zero strength is the raw rate.
        XCTAssertEqual(r.estimate(prior: 0.3, strength: 0), 1, accuracy: 1e-12)
    }

    func testRateIsAlwaysConsistent() {
        let r = HabitRate(hits: 5, trials: 2)
        XCTAssertEqual(r.hits, 2, "hits never exceed trials")
        let bad = HabitRate(hits: .nan, trials: -.infinity)
        XCTAssertEqual(bad, HabitRate())
        var w = HabitRate()
        w.record(true, weight: 0)
        w.record(true, weight: .nan)
        XCTAssertEqual(w, HabitRate())
    }

    func testMeanSmoothing() {
        var m = HabitMean()
        XCTAssertEqual(m.estimate(prior: 0.7, strength: 2), 0.7)
        m.record(0.9)
        m.record(0.5)
        XCTAssertEqual(m.raw!, 0.7, accuracy: 1e-12)
        XCTAssertEqual(m.estimate(prior: 0.1, strength: 2), (1.4 + 0.2) / 4, accuracy: 1e-12)
        m.record(.infinity)
        XCTAssertEqual(m.weight, 2, "non-finite measurements are ignored")
    }

    /// Each finished match multiplies older evidence by `matchDecay`, so recent matches weigh more.
    func testDecayMakesRecentMatchesWeighMore() {
        func match(heads: Bool, flips: Int) -> Coin {
            var c = Coin()
            for _ in 0..<flips { c.heads.record(heads) }
            return c
        }
        // Ten old matches of tails, then three of heads.
        var known: Coin?
        for _ in 0..<10 { known = HabitLearning.merged(known, match: match(heads: false, flips: 10)) }
        let tails = known!
        XCTAssertEqual(tails.heads.raw, 0)
        for _ in 0..<3 { known = HabitLearning.merged(known, match: match(heads: true, flips: 10)) }
        let now = known!.heads.raw!
        // Without decay heads would be 30/130 = 0.23; with it the three recent matches dominate.
        XCTAssertGreaterThan(now, 0.5)
        XCTAssertLessThan(now, 0.8)
        // Total evidence stays bounded: a geometric series toward flips / (1 - decay).
        var steady: Coin?
        for _ in 0..<200 { steady = HabitLearning.merged(steady, match: match(heads: true, flips: 10)) }
        XCTAssertEqual(steady!.heads.trials, 10 / (1 - HabitLearning.matchDecay), accuracy: 1e-6)
        // No history: the match itself.
        XCTAssertEqual(HabitLearning.merged(nil, match: match(heads: true, flips: 2)), match(heads: true, flips: 2))
    }

    func testConfidenceAndExploitation() {
        XCTAssertEqual(HabitLearning.confidence(0, halfAt: 5), 0)
        XCTAssertEqual(HabitLearning.confidence(5, halfAt: 5), 0.5, accuracy: 1e-12)
        XCTAssertGreaterThan(HabitLearning.confidence(100, halfAt: 5), 0.95)
        XCTAssertEqual(HabitLearning.confidence(.nan, halfAt: 5), 0)
        XCTAssertEqual(BotSkill.easy.exploitation, 0, "weak bots ignore what they learned")
        XCTAssertEqual(BotSkill.expert.exploitation, 1, "experts exploit it fully")
        XCTAssertLessThan(BotSkill.medium.exploitation, BotSkill.hard.exploitation)
        XCTAssertGreaterThan(BotSkill.medium.exploitation, 0)
    }

    func testLearnedHabitsCodableRoundTrip() throws {
        var c = Coin()
        c.heads.record(true)
        c.size.record(3)
        let stored = LearnedHabits(version: 2, matches: 4, payload: try JSONEncoder().encode(c))
        let decoded = try JSONDecoder().decode(LearnedHabits.self, from: try JSONEncoder().encode(stored))
        XCTAssertEqual(decoded, stored)
        XCTAssertEqual(try JSONDecoder().decode(Coin.self, from: decoded.payload), c)
        XCTAssertEqual(LearnedHabits(version: 1, matches: -3, payload: Data()).matches, 0)
    }

    func testGamesWithoutLearningHaveNoLearner() {
        XCTAssertNil(HabitLearner.make(for: Int.self))
    }
}
