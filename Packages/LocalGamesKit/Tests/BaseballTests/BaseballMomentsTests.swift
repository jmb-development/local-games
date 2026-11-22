import XCTest
import Foundation
import GameCore
import RealtimeKit
@testable import Baseball
#if canImport(simd)
import simd
#endif

/// The big moments (`SpoonBallMoments`): which card shows when on every phone, across whole games with computer
/// players over a laggy call that sometimes loses a view, the cards' words and VoiceOver lines, where the
/// now-batting card sits, and the home run trot (`Baseball.homeRunTrot`).
final class BaseballMomentsTests: XCTestCase {
    typealias B = Baseball
    typealias M = SpoonBallMoments
    typealias F = SpoonBallFraming
    typealias L = SpoonBallMomentLayout

    // MARK: A phone on the call

    /// One phone: views reach it `lag(n)` seconds after the host sends the n-th (in order, as a reliable call
    /// delivers them), or never when `drops(n)`. It samples what it shows at every host step and checks the rules
    /// as it goes.
    final class Phone {
        let name: String
        let client: BaseballClient
        let lag: (Int) -> Double
        let drops: (Int) -> Bool
        private var queue: [(at: Double, view: B.PublicView)] = []
        private var lastArrival = 0.0
        private var sent = 0

        /// Each card seen: the moment as first shown, when it was first and last seen, and how many separate
        /// times it came up (more than one is a double card).
        var seen: [String: (moment: M.Moment, first: Double, last: Double, runs: Int)] = [:]
        private var lastShown: String?
        /// When each card's starting view arrived here (the at-bat's first aim view, the switch of sides) and, for
        /// a home run, where its play began on this phone's clock.
        var starts: [String: Double] = [:]
        var homerPlays: [String: (playStart: Double, hit: B.HitRecord)] = [:]
        /// Problems found, with where.
        var problems: [String] = []
        /// Home runs whose trot was checked to the end, and samples of the trot.
        var trotsFinished = 0
        /// Samples of a now-batting card while a pitch was being aimed, by the shot it was over (the pitcher's
        /// own view or the batting shot), and what each place covers in each shot (worked out once).
        var aimingCards: [F.ShotKind: Int] = [:]
        /// The runs this phone says counted on each play (by pitch number), as the call slot and the home run card
        /// show them.
        var counted: [Int: Int] = [:]
        private var clear: [String: [String]] = [:]
        private var trot: (pitch: Int, s: [Double])?

        init(name: String, me: PlayerID, lag: @escaping (Int) -> Double, drops: @escaping (Int) -> Bool = { _ in false }) {
            self.name = name
            client = BaseballClient(me: me)
            self.lag = lag
            self.drops = drops
        }

        func send(_ view: B.PublicView, at now: Double) {
            let n = sent
            sent += 1
            guard !drops(n) else { return }
            lastArrival = max(lastArrival, now + lag(n))
            queue.append((lastArrival, view))
        }

        /// Delivers everything due by `t`, then samples at `t`.
        func advance(to t: Double) {
            while let next = queue.first, next.at <= t {
                queue.removeFirst()
                sample(at: next.at)
                finishTrot(at: next.at, next: next.view)
                client.receive(next.view, at: next.at)
                if next.view.phase == .play, next.view.hit != nil,
                   let runs = M.runsCounted(on: next.view) {
                    counted[next.view.pitchNumber] = runs
                }
                note(next.view, at: next.at)
            }
            sample(at: t)
        }

        private func note(_ view: B.PublicView, at t: Double) {
            guard let id = M.identity(of: view), starts[id] == nil else { return }
            switch view.phase {
            case .aim where view.balls == 0 && view.strikes == 0: starts[id] = t
            case .switchSides: starts[id] = t
            case .play: if let hit = view.hit { starts[id] = t; homerPlays[id] = (client.playArrival, hit) }
            default: break
            }
        }

        private func sample(at t: Double) {
            guard let view = client.view else { return }
            let shown = client.moment(at: t)
            if let shown {
                switch M.input(in: view) {
                case .timed:
                    problems.append("\(name): \(shown.id) over timed input (\(view.phase)) at \(t)")
                case .aiming:
                    // The pitcher and the batter are aiming: only the now-batting card, and only where it covers
                    // nothing either of them needs on this phone's own shot.
                    let place = L.nowBattingPlace(view, me: client.me)
                    let shot = F.shotKind(for: client, at: t)
                    if shown.card.kind != .nowBatting { problems.append("\(name): \(shown.id) while aiming at \(t)") }
                    let key = "\(place)-\(shot)"
                    if clear[key] == nil { clear[key] = BaseballMomentsTests.aimingProblems(place: place, shot: shot) }
                    for problem in clear[key] ?? [] { problems.append("\(name): \(problem) at \(t)") }
                    aimingCards[shot, default: 0] += 1
                case .none:
                    break
                }
                if shown.card.kind.phase != view.phase {
                    problems.append("\(name): \(shown.card.kind) card in \(view.phase) at \(t)")
                }
                if shown.age > shown.moment.duration + 1e-9 || shown.age < 0 {
                    problems.append("\(name): \(shown.id) past its time at \(t)")
                }
                if var record = seen[shown.id] {
                    if lastShown != shown.id { record.runs += 1 }
                    record.last = t
                    seen[shown.id] = record
                } else {
                    seen[shown.id] = (shown.moment, t, t, 1)
                }
            }
            lastShown = shown?.id
            checkTrot(view, at: t)
        }

        /// Through a home run on this phone: every runner only goes forward along the base path, in order (a
        /// runner never catches the one ahead), from the play's clock as this phone draws it.
        private func checkTrot(_ view: B.PublicView, at t: Double) {
            guard view.phase == .play, let hit = view.hit, hit.kind == .homeRun else { return }
            let time = client.motionTime(at: t)
            let s = (0..<4).map { start -> Double in
                guard hit.runners[start] == 4 else { return -1 }
                let r = B.runner(start: start, end: 4, hit: hit, held: client.heldUntil, at: time)
                if r.out { problems.append("\(name): runner \(start) out on a home run") }
                return r.s
            }
            if let last = trot, last.pitch == view.pitchNumber {
                for i in 0..<4 where s[i] >= 0 && s[i] < last.s[i] - 1e-9 {
                    problems.append("\(name): runner \(i) stepped back at \(t)")
                }
            }
            let order = (0..<4).filter { s[$0] >= 0 }
            for (a, b) in zip(order, order.dropFirst()) where s[a] > s[b] || (s[b] < 4 && s[a] >= s[b]) {
                problems.append("\(name): runner \(a) caught runner \(b) at \(t)")
            }
            trot = (view.pitchNumber, s)
        }

        /// The view after a home run arrives: by then the batter has touched home on this phone.
        private func finishTrot(at t: Double, next: B.PublicView) {
            guard let view = client.view, view.phase == .play, let hit = view.hit, hit.kind == .homeRun,
                  next.pitchNumber != view.pitchNumber || next.phase != .play else { return }
            let s = B.runner(start: 0, end: 4, hit: hit, at: client.motionTime(at: t)).s
            if abs(s - 4) > 1e-9 { problems.append("\(name): batter only at \(s) when the play ended at \(t)") }
            trotsFinished += 1
        }
    }

    /// A deterministic spread in 0..<1 for view `n` of a phone.
    static func spread(_ n: Int, _ salt: Int) -> Double {
        Double(((n &+ salt) &* 2_654_435_761) & 0xFFFF) / 65_536
    }

    /// Plays a whole game with computer players and feeds every public view to `phones`. `flight`: real flight
    /// on or off (`Baseball.realFlight` as the build has it unless a test pins it).
    @MainActor
    func play(skills: [BotSkill], seed: UInt64, flight: Bool = B.realFlight,
              phones: (BotArena<B>) -> [Phone]) throws -> (BotArena<B>, [Phone]) {
        let (arena, all, _) = try playCounting(skills: skills, seed: seed, flight: flight, phones: phones)
        return (arena, all)
    }

    /// `play`, also returning the runs the host added on each play with a hit (by pitch number): its score after
    /// the play less its score at the last step outside a play.
    @MainActor
    func playCounting(skills: [BotSkill], seed: UInt64, flight: Bool = B.realFlight,
                      phones: (BotArena<B>) -> [Phone]) throws
        -> (BotArena<B>, [Phone], [Int: (hit: B.HitRecord, counted: Int)]) {
        let arena = BotArena<B>(skills: skills, seed: seed) { $0.realFlightOn = flight }
        let all = phones(arena)
        var last = arena.publicView()
        var before = arena.state.runs
        var truth: [Int: (hit: B.HitRecord, counted: Int)] = [:]
        for p in all { p.send(last, at: 0) }
        while arena.result == nil, arena.step(until: 3600) {
            let view = arena.publicView()
            if arena.state.phase != .play { before = arena.state.runs }
            if view.phase == .play, let hit = view.hit {
                truth[view.pitchNumber] = (hit, view.runs[view.half] - before[view.half])
            }
            if view != last {
                last = view
                for p in all { p.send(view, at: arena.now) }
            }
            for p in all { p.advance(to: arena.now) }
        }
        XCTAssertNotNil(arena.result)
        for p in all { p.advance(to: arena.now + 5) }
        return (arena, all, truth)
    }

    // MARK: Whole games

    /// Over whole games: on every phone each now-batting, home run and inning card appears exactly once, at the
    /// moment its view arrived there (the home run's from its play's clock), never while input is live, and never
    /// longer than its time; phones on a laggy call see the same cards a lag later; a phone that loses views
    /// skips cards rather than doubling or sticking them; and the trot ends at home on every phone. Pinned to the
    /// rules table's plays (real flight off), the games it was written for; `testEachMomentShowsOnceWithRealFlight`
    /// plays the same with real flight.
    @MainActor
    func testEachMomentShowsOnceAtTheRightTimeOnEveryPhone() async throws {
        var homers = 0, innings = 0, atBats = 0, trots = 0
        var aiming: [F.ShotKind: Int] = [:]
        for (skills, seed) in [([BotSkill.expert, .expert], UInt64(3)), ([.expert, .hard, .expert, .medium], 8),
                               ([.hard, .expert, .easy], 21), ([.expert, .expert, .expert, .expert], 12),
                               ([.expert, .expert], 30)] {
            let (arena, phones) = try play(skills: skills, seed: seed, flight: false) { arena in
                [Phone(name: "on time", me: arena.ids[0], lag: { _ in 0 }),
                 Phone(name: "laggy", me: arena.ids[1], lag: { 0.15 + 0.25 * Self.spread($0, 7) }),
                 Phone(name: "lossy", me: arena.ids[0], lag: { 0.3 + 0.2 * Self.spread($0, 3) },
                       drops: { Self.spread($0, 11) < 0.12 })]
            }
            let state = arena.state
            // Every at-bat but each half's first after a switch of sides, whose batter the inning card names.
            let switches = 2 * (state.inning - 1) + state.half
            let expected: [M.Kind: Int] = [
                .nowBatting: state.battingOrder.reduce(0, +) - switches,
                .homeRun: state.stats.values.reduce(0) { $0 + $1.homeRuns },
                .inningChange: switches,
            ]
            homers += expected[.homeRun]!
            innings += expected[.inningChange]!
            atBats += expected[.nowBatting]!
            for phone in phones {
                XCTAssertEqual(phone.problems, [], "\(skills) seed \(seed)")
                for (id, record) in phone.seen {
                    XCTAssertEqual(record.runs, 1, "\(phone.name): \(id) came up \(record.runs) times")
                    XCTAssertLessThanOrEqual(record.last - record.first, record.moment.duration, "\(phone.name): \(id)")
                    // It starts when its view arrived here (sampled at the next host step, 1/30 s at most).
                    let start = try XCTUnwrap(phone.starts[id], "\(phone.name): \(id) with no view starting it")
                    if record.moment.card.kind == .homeRun {
                        let play = try XCTUnwrap(phone.homerPlays[id])
                        let lands = play.playStart + Baseball.homeRunClears(play.hit) + M.homeRunDelay
                        XCTAssertEqual(record.moment.start, min(lands, record.moment.end - M.homeRunShortest),
                                       accuracy: 1e-9)
                        XCTAssertGreaterThanOrEqual(record.moment.start, start, "\(phone.name): after the play arrived")
                    } else {
                        XCTAssertEqual(record.moment.start, start, accuracy: 1e-9, "\(phone.name): \(id)")
                    }
                    XCTAssertLessThan(record.first - record.moment.start, 0.05, "\(phone.name): \(id)")
                }
                let counts = Dictionary(grouping: phone.seen.values, by: { $0.moment.card.kind }).mapValues(\.count)
                for kind in M.Kind.allCases {
                    if phone.name == "lossy" {
                        // A half's first batter is named by the inning card; a phone that lost that card's view names
                        // them with a now-batting card instead (one each).
                        let missedInnings = kind == .nowBatting
                            ? max(0, expected[.inningChange]! - (counts[.inningChange] ?? 0)) : 0
                        XCTAssertLessThanOrEqual(counts[kind] ?? 0, expected[kind]! + missedInnings,
                                                 "\(kind) on the lossy phone")
                    } else {
                        XCTAssertEqual(counts[kind] ?? 0, expected[kind]!, "\(kind) on the \(phone.name) phone, seed \(seed)")
                    }
                }
            }
            // The same moment at about the same time: the laggy phone a lag behind.
            let (onTime, laggy) = (phones[0], phones[1])
            for (id, record) in onTime.seen {
                let other = try XCTUnwrap(laggy.seen[id], id)
                XCTAssertEqual(other.moment.start - record.moment.start, 0.275, accuracy: 0.126, id)
                XCTAssertEqual(other.moment.card, record.moment.card, id)
            }
            for phone in phones { for (shot, n) in phone.aimingCards { aiming[shot, default: 0] += n } }
            trots += phones[0].trotsFinished
            XCTAssertEqual(phones[0].trotsFinished, expected[.homeRun]!)
            XCTAssertEqual(phones[1].trotsFinished, expected[.homeRun]!)
        }
        print("Spoon Ball moments: \(atBats) now batting, \(homers) home runs, \(innings) inning cards, \(trots) trots")
        XCTAssertGreaterThan(homers, 0, "the games include home runs")
        XCTAssertGreaterThan(innings, 6)
        XCTAssertGreaterThan(aiming[.moundSide] ?? 0, 0, "now-batting cards seen on the pitcher's own phone")
        XCTAssertGreaterThan(aiming[.batting] ?? 0, 0, "and on the batting shot")
    }

    /// `testEachMomentShowsOnceAtTheRightTimeOnEveryPhone` with real flight: the same checks on every phone,
    /// except that the lossy phone's now-batting cards are held to the rule the cards follow rather than to a
    /// count. A half's first batter gets no now-batting card because the inning card just named them
    /// (`SpoonBallMoments`); a phone that lost the inning card's view never saw that, so it introduces the batter
    /// instead. So every now-batting card the lossy phone shows is one the on-time phone showed too, or the first
    /// at-bat of a half whose inning card it lost, and no more than that.
    @MainActor
    func testEachMomentShowsOnceWithRealFlight() async throws {
        var homers = 0, innings = 0, atBats = 0, trots = 0, introducedAgain = 0
        for (skills, seed) in [([BotSkill.expert, .expert], UInt64(3)), ([.expert, .hard, .expert, .medium], 8),
                               ([.hard, .expert, .easy], 21), ([.expert, .expert, .expert, .expert], 12),
                               ([.expert, .expert], 30)] {
            let (arena, phones) = try play(skills: skills, seed: seed, flight: true) { arena in
                [Phone(name: "on time", me: arena.ids[0], lag: { _ in 0 }),
                 Phone(name: "laggy", me: arena.ids[1], lag: { 0.15 + 0.25 * Self.spread($0, 7) }),
                 Phone(name: "lossy", me: arena.ids[0], lag: { 0.3 + 0.2 * Self.spread($0, 3) },
                       drops: { Self.spread($0, 11) < 0.12 })]
            }
            let state = arena.state
            XCTAssertTrue(state.realFlightOn)
            // Every at-bat but each half's first after a switch of sides, whose batter the inning card names.
            let switches = 2 * (state.inning - 1) + state.half
            let expected: [M.Kind: Int] = [
                .nowBatting: state.battingOrder.reduce(0, +) - switches,
                .homeRun: state.stats.values.reduce(0) { $0 + $1.homeRuns },
                .inningChange: switches,
            ]
            homers += expected[.homeRun]!
            innings += expected[.inningChange]!
            atBats += expected[.nowBatting]!
            for phone in phones {
                XCTAssertEqual(phone.problems, [], "\(skills) seed \(seed)")
                for (id, record) in phone.seen {
                    XCTAssertEqual(record.runs, 1, "\(phone.name): \(id) came up \(record.runs) times")
                    XCTAssertLessThanOrEqual(record.last - record.first, record.moment.duration, "\(phone.name): \(id)")
                    let start = try XCTUnwrap(phone.starts[id], "\(phone.name): \(id) with no view starting it")
                    if record.moment.card.kind == .homeRun {
                        let play = try XCTUnwrap(phone.homerPlays[id])
                        let lands = play.playStart + Baseball.homeRunClears(play.hit) + M.homeRunDelay
                        XCTAssertEqual(record.moment.start, min(lands, record.moment.end - M.homeRunShortest),
                                       accuracy: 1e-9)
                        XCTAssertGreaterThanOrEqual(record.moment.start, start, "\(phone.name): after the play arrived")
                    } else {
                        XCTAssertEqual(record.moment.start, start, accuracy: 1e-9, "\(phone.name): \(id)")
                    }
                    XCTAssertLessThan(record.first - record.moment.start, 0.05, "\(phone.name): \(id)")
                }
                let counts = Dictionary(grouping: phone.seen.values, by: { $0.moment.card.kind }).mapValues(\.count)
                for kind in M.Kind.allCases where phone.name != "lossy" {
                    XCTAssertEqual(counts[kind] ?? 0, expected[kind]!, "\(kind) on the \(phone.name) phone, seed \(seed)")
                }
            }
            // The lossy phone: never a card the game didn't have, and a half's first batter only for a lost inning
            // card.
            let (onTime, laggy, lossy) = (phones[0], phones[1], phones[2])
            func ids(_ phone: Phone, _ kind: M.Kind) -> Set<String> {
                Set(phone.seen.filter { $0.value.moment.card.kind == kind }.keys)
            }
            XCTAssertTrue(ids(lossy, .homeRun).isSubset(of: ids(onTime, .homeRun)), "seed \(seed)")
            XCTAssertTrue(ids(lossy, .inningChange).isSubset(of: ids(onTime, .inningChange)), "seed \(seed)")
            let lostInnings = ids(onTime, .inningChange).subtracting(ids(lossy, .inningChange))
            for id in ids(lossy, .nowBatting).subtracting(ids(onTime, .nowBatting)) {
                // "bat-<inning>-<half>-<outs>-<runs 0>-<runs 1>-<bases>-<batter>": the half's first at-bat.
                let parts = id.split(separator: "-")
                XCTAssertTrue(parts.count >= 8 && parts[3] == "0" && parts[6] == "0", "\(id): not a half's first at-bat")
                XCTAssertTrue(parts.count >= 3 && lostInnings.contains("inning-\(parts[1])-\(parts[2])"),
                              "\(id) introduced on the lossy phone though its inning card showed there, seed \(seed)")
                introducedAgain += 1
            }
            for kind in [M.Kind.homeRun, .inningChange] {
                XCTAssertLessThanOrEqual(ids(lossy, kind).count, expected[kind]!, "\(kind) on the lossy phone")
            }
            XCTAssertLessThanOrEqual(ids(lossy, .nowBatting).count, expected[.nowBatting]! + lostInnings.count,
                                     "now batting on the lossy phone")
            for (id, record) in onTime.seen {
                let other = try XCTUnwrap(laggy.seen[id], id)
                XCTAssertEqual(other.moment.start - record.moment.start, 0.275, accuracy: 0.126, id)
                XCTAssertEqual(other.moment.card, record.moment.card, id)
            }
            trots += phones[0].trotsFinished
            XCTAssertEqual(phones[0].trotsFinished, expected[.homeRun]!)
            XCTAssertEqual(phones[1].trotsFinished, expected[.homeRun]!)
        }
        print("Spoon Ball moments, real flight: \(atBats) now batting, \(homers) home runs, \(innings) inning cards, "
              + "\(trots) trots, \(introducedAgain) first batters introduced after a lost inning card")
        XCTAssertGreaterThan(homers, 0, "the games include home runs")
        XCTAssertGreaterThan(innings, 6)
    }

    // MARK: One card at a time

    /// The now-batting card starts with the at-bat's first aim view, isn't restarted by a later view of the same
    /// at-bat (a ball, a pitcher stepping in), is gone the moment the pitch is thrown, and doesn't come back.
    func testNowBattingStartsWithTheAtBatAndEndsWithThePitch() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 5)
        var moments = M()
        var view = sim.publicView()
        XCTAssertEqual(view.phase, .aim)
        moments.receive(view, at: 10, playStart: 0)
        let shown = try XCTUnwrap(moments.shown(at: 10.5))
        XCTAssertEqual(shown.card, .nowBatting(batter: sim[0], team: 0, hits: 0))
        XCTAssertEqual(shown.moment.start, 10)
        XCTAssertEqual(shown.moment.end, 10 + M.nowBattingSeconds)
        XCTAssertNil(moments.shown(at: 9.99), "not before its view")
        moments.receive(view, at: 11, playStart: 0)
        XCTAssertEqual(moments.shown(at: 11.2)?.moment.start, 10, "the same view again doesn't restart it")

        var pitch = view
        pitch.phase = .pitch
        moments.receive(pitch, at: 11.3, playStart: 0)
        XCTAssertNil(moments.shown(at: 11.31), "gone once the pitch is live")
        moments.receive(view, at: 11.5, playStart: 0)
        XCTAssertNil(moments.shown(at: 11.6), "and never back for this at-bat")

        // The next pitch of the same at-bat: no new card.
        view.balls = 1
        moments.receive(view, at: 13, playStart: 0)
        XCTAssertNil(moments.shown(at: 13.1))
        // A new at-bat (an out made): a new card.
        view.balls = 0
        view.outs = 1
        moments.receive(view, at: 20, playStart: 0)
        XCTAssertEqual(moments.shown(at: 20.1)?.moment.start, 20)
        XCTAssertNil(moments.shown(at: 20 + M.nowBattingSeconds), "over at its end")
        XCTAssertFalse(moments.isPending(at: 20 + M.nowBattingSeconds))

        // Joining mid at-bat (count not 0 and 0): no card.
        var late = M()
        view.outs = 2
        view.strikes = 2
        late.receive(view, at: 30, playStart: 0)
        XCTAssertNil(late.shown(at: 30.1))
    }

    /// The fade: from nothing in, fully up through the middle, out to nothing at the end; the rise settles.
    func testCardsFadeInAndOut() {
        let moment = M.Moment(card: .homeRun(batter: nil, team: 0, runs: 1), id: "x", start: 0, end: 1.8)
        XCTAssertEqual(M.Shown(moment: moment, age: 0).opacity, 0)
        XCTAssertEqual(M.Shown(moment: moment, age: 0.9).opacity, 1)
        XCTAssertEqual(M.Shown(moment: moment, age: 1.8).opacity, 0, accuracy: 1e-9)
        XCTAssertEqual(M.Shown(moment: moment, age: 0).rise, M.risePoints)
        XCTAssertEqual(M.Shown(moment: moment, age: M.riseSeconds).rise, 0)
        XCTAssertEqual(M.Shown(moment: moment, age: 0.9).progress, 0.5, accuracy: 1e-9)
    }

    /// The inning card shows for its time inside the switch of sides; the home run card from just after the ball
    /// lands, on the play's clock, gone before the play ends, and it counts the runs that actually scored.
    func testInningAndHomeRunCardsKeepToTheirPhase() throws {
        let sim = GameSimulator<B>(playerCount: 4, seed: 2)
        var moments = M()
        var view = sim.publicView()
        view.phase = .switchSides
        view.inning = 2
        view.half = 0
        view.runs = [3, 1]
        view.phaseSeconds = B.switchSidesSeconds
        moments.receive(view, at: 5, playStart: 0)
        let inning = try XCTUnwrap(moments.shown(at: 5.1))
        XCTAssertEqual(inning.card, .inningChange(inning: 2, half: 0, runs: [3, 1], batter: view.batter))
        XCTAssertEqual(inning.moment.duration, M.inningSeconds, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(inning.moment.duration, B.switchSidesSeconds - M.endMargin)

        // A home run with the bases loaded in a view that says the host counted two (`HitRecord.counted`): the card
        // follows the host's count, not the runners who crossed.
        var pitch = view
        pitch.phase = .pitch
        pitch.runs = [3, 1]
        moments.receive(pitch, at: 8, playStart: 0)
        XCTAssertNil(moments.shown(at: 8.1), "the inning card is gone once the side has switched")
        var hit = B.HitRecord(kind: .homeRun, speed: 60, launch: 30, spray: 0, hang: 2.4, distance: 110, fielder: 7,
                              fieldX: 0, fieldY: 96, fieldTime: 2.4, runners: [4, 4, 4, 4], runs: 4)
        hit.counted = 2
        var play = pitch
        play.phase = .play
        play.hit = hit
        play.call = .inPlay
        play.runs = [5, 1]
        moments.receive(play, at: 9, playStart: 8.8)
        XCTAssertNil(moments.shown(at: 8.8 + B.homeRunClears(hit)), "not before the ball has cleared the wall")
        let homer = try XCTUnwrap(moments.shown(at: 8.8 + B.homeRunClears(hit) + M.homeRunDelay + 0.01))
        XCTAssertEqual(homer.card, .homeRun(batter: play.batter, team: 0, runs: 2))
        XCTAssertLessThanOrEqual(homer.moment.end, 8.8 + hit.duration - M.endMargin + 1e-9)
        XCTAssertEqual(homer.moment.start, 8.8 + B.homeRunClears(hit) + M.homeRunDelay, accuracy: 1e-9)
        XCTAssertEqual(homer.moment.duration, M.homeRunSeconds, accuracy: 1e-9)

        // A very high one still gets its card before the play is over. (The play waits for the trot now,
        // `homeRunLength`, so only a ball higher than any real one gets the shortest card.)
        var high = M()
        var tall = hit
        tall.hang = 6.5
        XCTAssertGreaterThan(B.homeRunClears(tall) + M.homeRunDelay + M.homeRunSeconds, tall.duration - M.endMargin)
        tall.counted = 4
        play.hit = tall
        play.pitchNumber += 1
        high.receive(play, at: 0, playStart: 0)
        let late = try XCTUnwrap(high.shown(at: tall.duration - M.endMargin - 0.01))
        XCTAssertEqual(late.moment.duration, M.homeRunShortest, accuracy: 1e-9)
        XCTAssertEqual(late.card, .homeRun(batter: play.batter, team: 0, runs: 4), "no score before it: all four")
    }

    /// What players are doing: aiming (the pitcher with their chips and pad, the batter with theirs) in the aim
    /// phase, which only the now-batting card shows in, and only where it covers none of it
    /// (`testNowBattingCardIsClearOfThePitchAndTheControls`); timed input (the swing, the catch, the throw) that no
    /// card shows over; and dead time.
    func testInputIsLiveForTheAimThePitchTheChanceAndTheThrow() {
        let sim = GameSimulator<B>(playerCount: 2, seed: 1)
        var view = sim.publicView()
        XCTAssertEqual(view.phase, .aim)
        XCTAssertEqual(M.input(in: view), .aiming, "the pitcher's chips and pad, the batter's ring")
        XCTAssertTrue(M.isInputLive(view))
        view.phase = .pitch
        XCTAssertEqual(M.input(in: view), .timed)
        view.phase = .play
        XCTAssertEqual(M.input(in: view), .none)
        view.chance = B.FieldChance(fielder: 7, x: 0, y: 60, time: 2, window: 0.3, hang: 2, dive: false)
        XCTAssertEqual(M.input(in: view), .timed)
        XCTAssertNil(M.identity(of: view), "no card belongs to an open chance")
        view.phase = .switchSides
        view.chance = nil
        XCTAssertEqual(M.input(in: view), .none)
        for kind in M.Kind.allCases {
            var probe = view
            probe.phase = kind.phase
            XCTAssertNotEqual(M.input(in: probe), .timed, "\(kind)'s phase has no timed input")
            XCTAssertEqual(M.input(in: probe) == .aiming, kind == .nowBatting, "\(kind)")
        }
        view.finished = true
        view.phase = .aim
        XCTAssertEqual(M.input(in: view), .none)
    }

    // MARK: Words

    func testNowBattingWords() {
        let ava = PlayerID("p1"), ben = PlayerID("p2")
        let names = [ava: "Ava", ben: "Ben"]
        func text(_ card: M.Card, me: PlayerID?) -> M.CardText {
            M.text(for: card, me: me, myTeam: nil) { names[$0] ?? "?" }
        }
        let first = text(.nowBatting(batter: ben, team: 1, hits: 0), me: ava)
        XCTAssertEqual(first.title, "Now batting")
        XCTAssertEqual(first.name, "Ben")
        XCTAssertNil(first.detail, "no stat before the first hit")
        XCTAssertEqual(first.voiceOver, "Now batting, Ben, Basils")
        let two = text(.nowBatting(batter: ben, team: 1, hits: 2), me: ava)
        XCTAssertEqual(two.detail, "2 hits today")
        XCTAssertEqual(two.voiceOver, "Now batting, Ben, Basils, 2 hits today")
        XCTAssertEqual(text(.nowBatting(batter: ava, team: 0, hits: 1), me: ava).voiceOver,
                       "Your turn to bat, Ava, Tomatoes, 1 hit today")
        XCTAssertNil(M.hitsLine(nil))
        XCTAssertEqual(M.hitsLine(1), "1 hit today")
    }

    func testHomeRunWords() {
        let ava = PlayerID("p1")
        let text = M.text(for: .homeRun(batter: ava, team: 0, runs: 3), me: nil, myTeam: nil) { _ in "Ava" }
        XCTAssertEqual(text.title, "Home run!")
        XCTAssertEqual(text.name, "Ava")
        XCTAssertEqual(text.detail, "3 runs")
        XCTAssertEqual(text.voiceOver, "Home run, Ava, Tomatoes, 3 runs")
        let solo = M.text(for: .homeRun(batter: ava, team: 1, runs: 1), me: nil, myTeam: nil) { _ in "Ava" }
        XCTAssertEqual(solo.voiceOver, "Home run, Ava, Basils, 1 run")
    }

    func testInningWords() {
        let cleo = PlayerID("p3")
        let card = M.Card.inningChange(inning: 2, half: 0, runs: [3, 1], batter: cleo)
        let batting = M.text(for: card, me: cleo, myTeam: 0) { _ in "Cleo" }
        XCTAssertEqual(batting.title, "Top 2")
        XCTAssertEqual(batting.detail, "Tomatoes bat")
        XCTAssertEqual(batting.name, "Cleo")
        XCTAssertEqual(batting.note, "Your team bats")
        XCTAssertEqual(batting.voiceOver, "Top of inning 2. Tomatoes 3, Basils 1. Tomatoes bat, Cleo is up first. Your team bats.")
        let fielding = M.text(for: card, me: nil, myTeam: 1) { _ in "Cleo" }
        XCTAssertEqual(fielding.note, "Your team fields")
        let watching = M.text(for: .inningChange(inning: 3, half: 1, runs: [0, 2], batter: nil), me: nil, myTeam: nil) { _ in "" }
        XCTAssertEqual(watching.title, "Bottom 3")
        XCTAssertNil(watching.note)
        XCTAssertEqual(watching.voiceOver, "Bottom of inning 3. Tomatoes 0, Basils 2. Basils bat.")
    }

    /// The card's words from a real view: the batter's hits come from the host's stats, in the view.
    @MainActor
    func testTheViewCarriesTheBattersHits() async throws {
        let arena = BotArena<B>(skills: [.expert, .expert], seed: 9)
        XCTAssertEqual(arena.publicView().batterHits, 0)
        // Once a batter has a hit, their next at-bat's card says so.
        var found = false
        while !found, arena.result == nil, arena.step(until: 3600) {
            let view = arena.publicView()
            guard view.phase == .aim, view.batterHits ?? 0 > 0, view.balls == 0, view.strikes == 0 else { continue }
            var moments = M()
            moments.receive(view, at: 0, playStart: 0)
            let shown = try XCTUnwrap(moments.shown(at: 0.1))
            guard case let .nowBatting(batter, _, hits) = shown.card else { return XCTFail("\(shown.card)") }
            XCTAssertEqual(batter, arena.state.batter)
            XCTAssertEqual(hits, arena.state.stats[batter]?.hits)
            XCTAssertNotNil(M.hitsLine(hits))
            found = true
        }
        XCTAssertTrue(found, "a batter got a hit")
    }

    /// Each card is announced once, however often it is drawn.
    func testAnnouncedOnce() {
        let client = BaseballClient(me: PlayerID("p1"))
        XCTAssertTrue(client.shouldAnnounce("bat-1"))
        XCTAssertFalse(client.shouldAnnounce("bat-1"))
        XCTAssertTrue(client.shouldAnnounce("inning-2-0"))
    }

    // MARK: Where the now-batting card sits

    /// The two phone shapes the framing tests use (iPhone SE, and an 852 x 393 phone with 59 pt Dynamic Island
    /// insets and a 21 pt home bar), each with the app's Leave and menu circles and, for the pitching shot, the
    /// pitcher's chips (bottom-left, with the aim clock) and pad and gauge (bottom-right), each with its margin as
    /// `BaseballFramingTests` has them.
    static let screens: [(layout: SpoonBallLayout, chrome: CGRect, chips: CGRect, pad: CGRect)] = [
        (SpoonBallLayout(size: CGSize(width: 667, height: 375)), CGRect(x: 0, y: 0, width: 94, height: 50),
         CGRect(x: 0, y: 175, width: 190, height: 200), CGRect(x: 470, y: 195, width: 197, height: 180)),
        (SpoonBallLayout(size: CGSize(width: 852, height: 393), leading: 59, trailing: 59, bottom: 21),
         CGRect(x: 0, y: 0, width: 153, height: 50), CGRect(x: 0, y: 170, width: 245, height: 223),
         CGRect(x: 595, y: 195, width: 257, height: 198)),
    ]

    /// A piece's silhouette on screen as a box (its foot ring, its shoulder and its cap), as in the framing tests.
    static func silhouette(_ shot: F.Shot, feet: SIMD3<Float>, height: Float = F.figureHeight,
                           on size: SIMD2<Float>) -> CGRect? {
        var xs: [Float] = [], ys: [Float] = []
        let rings: [(Float, Float)] = [(0, F.figureRadius), (0.8 * height, 0.8 * F.figureRadius),
                                       (height, 0.35 * F.figureRadius)]
        for k in 0..<24 {
            let a = Float(k) / 24 * 2 * .pi
            for (h, r) in rings {
                guard let p = shot.project(feet + [r * cos(a), h, r * sin(a)], width: size.x, height: size.y) else {
                    return nil
                }
                xs.append(p.x)
                ys.append(p.y)
            }
        }
        return CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                      height: CGFloat(ys.max()! - ys.min()!))
    }

    /// What the now-batting card at `place` would cover while a pitch is aimed, on a phone in `shot`, on both phone
    /// shapes (empty: nothing). Batting shot: the top row, the batter's pad and its label, the call slot and the
    /// Swing disc, and the pitcher, the ball in the hand and the top of the zone below it. The pitcher's view (the
    /// mound shot, and the raised pitching shot it replaced; their controls live): the top row, the chips, the pad and gauge, and every piece on
    /// screen (the pitcher, the ball, the zone, the batter, the catcher, the infielders and runners on every base).
    static func aimingProblems(place: L.Place, shot: F.ShotKind) -> [String] {
        var problems: [String] = []
        let moundTop = F.moundTop
        let pitcher = F.world(B.fielderHomes[0], height: moundTop)
        for screen in screens {
            let layout = screen.layout
            let size = SIMD2<Float>(Float(layout.size.width), Float(layout.size.height))
            let card = L.nowBatting(in: layout, place: place)
            let on = "\(place) card in the \(shot) shot on \(Int(size.x)) x \(Int(size.y))"
            if card.minX < layout.leading || card.maxX > layout.size.width - layout.trailing {
                problems.append("\(on): off the safe area")
            }
            var rects: [(CGRect, String)] = [(screen.chrome, "chrome"),
                                             (layout.scoreboard.insetBy(dx: -2, dy: -2), "scoreboard")]
            var pieces: [(CGRect, String)] = []
            var points: [(SIMD3<Float>, String)] = [(F.handSpot, "ball in hand"),
                                                    (pitcher + [0, F.figureHeight, 0], "pitcher's head")]
            let edge = F.zoneOuter
            for (x, y) in [(-edge, edge), (edge, edge)] { points.append(([x, F.zoneY + y, 0], "zone top")) }
            switch shot {
            case .batting:
                rects += layout.battingHUD.map { ($0.rect.insetBy(dx: -2, dy: -2), $0.name) }
            case .pitching, .moundSide:
                rects += [(screen.chips, "pitch chips"), (screen.pad, "pad")]
                for (x, y) in [(-edge, -edge), (edge, -edge)] { points.append(([x, F.zoneY + y, 0], "zone bottom")) }
                var feet: [(SIMD3<Float>, Float, String)] = [(pitcher, F.figureHeight, "pitcher"),
                                                             (F.batterSpot, F.figureHeight, "batter"),
                                                             (F.catcherSpot, F.catcherHeight, "catcher")]
                for i in 2...5 { feet.append((F.world(B.fielderHomes[i], height: F.boardTop), F.figureHeight, "fielder \(i)")) }
                for base in 1...3 {
                    let spot = F.world(B.basePath(Double(base) + B.leadOff(base: base)), height: F.boardTop)
                    feet.append((spot, F.figureHeight, "runner on \(base)"))
                }
                for (spot, height, what) in feet {
                    if let box = silhouette(shot.shot, feet: spot, height: height, on: size) { pieces.append((box, what)) }
                }
            default:
                problems.append("\(on): no card is drawn over this shot while aiming")
            }
            for (rect, what) in rects where card.intersects(rect) { problems.append("\(on): over the \(what)") }
            for (box, what) in pieces where card.insetBy(dx: -4, dy: -4).intersects(box) {
                problems.append("\(on): over the \(what) at \(box)")
            }
            for (p, what) in points {
                guard let s = shot.shot.project(p, width: size.x, height: size.y) else { continue }
                if card.insetBy(dx: -4, dy: -4).contains(CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))) {
                    problems.append("\(on): over the \(what) at \(s)")
                }
            }
            if shot == .batting, place == .band {
                // The pitcher, the ball and the zone are below the band, not beside it.
                for (p, what) in points {
                    guard let s = shot.shot.project(p, width: size.x, height: size.y) else { continue }
                    if CGFloat(s.y) <= card.maxY + 4 { problems.append("\(on): the \(what) not under the card") }
                }
            }
        }
        return problems
    }

    /// The now-batting card covers nothing anyone is aiming with or at: one row in the top band on every phone in
    /// the batting shot (under the top row; the pitcher, the ball in the hand and the zone below it; the pad, the
    /// call slot and the Swing disc beside it), and on the pitcher's own phone a small stacked card in the
    /// top-left corner of the pitcher's view from behind the mound (and of the raised pitching shot before it),
    /// clear of their chips and pad and of every piece on the infield. (A
    /// high Simmer floats up into the band in flight, but the card is long gone by then: it ends when the pitch
    /// view arrives, at the start of the 0.8 s wind-up.) The band would cover the infield in the pitching shot,
    /// which is why the pitcher's card goes in the corner. At the toy scale the batting shot is the low
    /// strike-zone camera, with the pitcher in the zone's opening, so the band is clear there too (`battingPlace`).
    func testNowBattingCardIsClearOfThePitchAndTheControls() throws {
        XCTAssertEqual(L.battingPlace, .band)
        XCTAssertEqual(Self.aimingProblems(place: L.battingPlace, shot: .batting), [])
        // Today's look (people 1.0, zone as designed), which the knobs can still be set back to: the band.
        SpoonBallProportions.trying = 1
        SpoonBallProportions.tryingZoneFit = 0
        XCTAssertEqual(L.battingPlace, .band)
        XCTAssertEqual(Self.aimingProblems(place: .band, shot: .batting), [])
        SpoonBallProportions.trying = nil
        SpoonBallProportions.tryingZoneFit = nil
        XCTAssertEqual(Self.aimingProblems(place: .pitcherCorner, shot: .moundSide), [])
        XCTAssertEqual(Self.aimingProblems(place: .pitcherCorner, shot: .pitching), [])
        XCTAssertFalse(Self.aimingProblems(place: .band, shot: .pitching).isEmpty, "the band over the infield")
        for screen in Self.screens {
            XCTAssertGreaterThan(L.nowBatting(in: screen.layout).minY, screen.layout.scoreboard.maxY)
        }
        // Who gets which: the pitcher the corner, everyone else (the batter, the fielders, a watcher) the batting
        // shot's place.
        let sim = GameSimulator<B>(playerCount: 4, seed: 3)
        let view = sim.publicView()
        let pitcher = try XCTUnwrap(view.pitcher), batter = try XCTUnwrap(view.batter)
        XCTAssertEqual(L.nowBattingPlace(view, me: pitcher), .pitcherCorner)
        XCTAssertEqual(L.nowBattingPlace(view, me: batter), L.battingPlace)
        XCTAssertEqual(L.nowBattingPlace(view, me: nil), L.battingPlace)
        for id in sim.ids {
            let client = BaseballClient(me: id)
            client.receive(view, at: 0)
            let shot = F.shotKind(for: client, at: 0.1)
            XCTAssertEqual(shot, id == pitcher ? .moundSide : .batting)
        }
    }

    /// The home run banner is a short strip along the top edge, between the app's circles and the scoreboard and
    /// ending above y 45, so in the shots the camera pulls back to for the trot (the infield and the whole field)
    /// it covers none of the diamond: no base, no runner anywhere on the base path, no infielder and not the
    /// pitcher, on the smallest phone and on one with a Dynamic Island.
    func testHomeRunBannerIsClearOfTheDiamond() throws {
        let moundTop = F.moundTop
        for screen in Self.screens {
            let layout = screen.layout
            let size = SIMD2<Float>(Float(layout.size.width), Float(layout.size.height))
            let card = L.homeRun(in: layout)
            XCTAssertLessThanOrEqual(card.maxY, 45, "along the top edge on \(size)")
            XCTAssertEqual(card.width, L.homeRunSize.width, "full width on \(size)")
            XCTAssertGreaterThanOrEqual(card.minX, layout.leading)
            XCTAssertLessThanOrEqual(card.maxX, layout.size.width - layout.trailing)
            for (rect, what) in [(screen.chrome, "chrome"), (layout.scoreboard.insetBy(dx: -2, dy: -2), "scoreboard"),
                                 (layout.column, "bottom-left column")] {
                XCTAssertFalse(card.intersects(rect), "over the \(what) on \(size)")
            }
            for (name, shot) in [("infield", F.infield), ("field", F.field)] {
                var pieces: [(SIMD3<Float>, Float, String)] = [
                    (F.world(B.fielderHomes[0], height: moundTop), F.figureHeight, "pitcher"),
                ]
                for i in 2...5 {
                    pieces.append((F.world(B.fielderHomes[i], height: F.boardTop), F.figureHeight, "fielder \(i)"))
                }
                for k in 0...16 {
                    let s = Double(k) / 4
                    pieces.append((F.world(B.basePath(s), height: F.boardTop), F.figureHeight, "runner at \(s)"))
                }
                for (feet, height, what) in pieces {
                    let box = try XCTUnwrap(Self.silhouette(shot, feet: feet, height: height, on: size), what)
                    XCTAssertFalse(card.insetBy(dx: -4, dy: -4).intersects(box),
                                   "over the \(what) in the \(name) shot on \(size): \(box)")
                }
                for base in 0...3 {
                    let p = try XCTUnwrap(shot.project(F.world(B.basePosition(base), height: F.boardTop),
                                                       width: size.x, height: size.y))
                    XCTAssertGreaterThan(CGFloat(p.y), card.maxY + 20, "base \(base) in the \(name) shot on \(size)")
                }
            }
        }
    }

    // MARK: Runs that count

    /// A grand slam with the team three runs into the half (no cap on a half's runs): the host counts all four and
    /// sends that with the play (`HitRecord.counted`). A phone that joins mid-half, with no earlier view of it,
    /// shows four on the home run card and in the call slot (`runsCounted`), what the scoreboard adds; the card
    /// speaks for the call, so the call slot leaves its own "Home run" out while it is up. A play that makes the
    /// third out counts none, and an old view without the field says every runner who crossed.
    func testAGrandSlamShowsTheHostsCountOnAPhoneThatJoinsMidHalf() throws {
        let sim = GameSimulator<B>(playerCount: 4, seed: 2)
        var state = sim.state
        state.phase = .pitch
        state.runs = [3, 0]
        state.halfRuns = 3
        state.bases = 0b111
        let hit = B.HitRecord(kind: .homeRun, speed: 60, launch: 30, spray: 0, hang: 2.4, distance: 110, fielder: 7,
                              fieldX: 0, fieldY: 96, fieldTime: 2.4, runners: [4, 4, 4, 4], runs: 4)
        _ = B.applyHit(&state, hit)
        // The runs go on as the ball clears the wall, not at contact.
        XCTAssertEqual(state.runs, [3, 0], "not on the board at the crack of the spoon")
        let clears = try XCTUnwrap(state.homeRunScoresAt)
        XCTAssertEqual(clears, B.homeRunClears(hit), accuracy: 1e-9)
        XCTAssertNil(B.stepHomeRun(&state, at: clears - 0.05))
        XCTAssertEqual(state.runs, [3, 0])
        _ = B.stepHomeRun(&state, at: clears)
        XCTAssertEqual(state.runs, [7, 0], "the scoreboard adds four")
        XCTAssertNil(state.homeRunScoresAt)
        XCTAssertEqual(state.hit?.counted, 4)
        let play = B.publicView(state)
        XCTAssertEqual(play.phase, .play)
        XCTAssertEqual(play.hit?.counted, 4, "sent with the play")

        let joiner = BaseballClient(me: sim[3])
        joiner.receive(play, at: 20)
        XCTAssertEqual(M.runsCounted(on: play), 4, "what the call slot says")
        let m = try XCTUnwrap(joiner.moments.current)
        XCTAssertEqual(m.card, .homeRun(batter: play.batter, team: 0, runs: 4))
        XCTAssertEqual(M.text(for: m.card, me: nil, myTeam: nil) { _ in "Ava" }.detail, "4 runs")
        XCTAssertNotNil(joiner.moment(at: m.start + 0.1))
        XCTAssertTrue(joiner.moments.takesOverCall(for: play))

        // The third out: nothing counts.
        var last = sim.state
        last.phase = .pitch
        last.outs = 2
        last.bases = 0b100
        let out = B.HitRecord(kind: .flyOut, speed: 40, launch: 40, spray: 0, hang: 2.0, distance: 80, fielder: 7,
                              fieldX: 0, fieldY: 80, fieldTime: 2.0, runners: [0, -1, -1, 4], runs: 1)
        _ = B.applyHit(&last, out)
        XCTAssertEqual(last.hit?.counted, 0)
        XCTAssertEqual(M.runsCounted(on: B.publicView(last)), 0)
        XCTAssertFalse(joiner.moments.takesOverCall(for: B.publicView(last)), "not another play's call")

        // A view from before the field: every runner who crossed.
        var old = play
        old.hit?.counted = nil
        XCTAssertEqual(M.runsCounted(on: old), 4)
    }

    /// In real games with computer players: on every phone, the one that loses views included, the runs it says
    /// counted are exactly the runs the host added. (These games used to include plays the five-run half-inning
    /// limit cut short; there is no limit now, and a play the third out cuts short is checked in
    /// `testAGrandSlamShowsTheHostsCountOnAPhoneThatJoinsMidHalf`: none turned up in 120 such games.)
    @MainActor
    func testRunsCountedMatchTheHostInWholeGames() async throws {
        var plays = 0
        for (skills, seed) in [([BotSkill.expert, .easy], UInt64(1)), ([.easy, .expert], 11),
                               ([.expert, .expert, .easy, .easy], 15), ([.expert, .medium], 5),
                               ([.expert, .expert, .expert, .expert], 12), ([.expert, .easy], 2),
                               ([.expert, .easy], 18)] {
            let (_, phones, truth) = try playCounting(skills: skills, seed: seed) { arena in
                [Phone(name: "on time", me: arena.ids[0], lag: { _ in 0 }),
                 Phone(name: "laggy", me: arena.ids[1], lag: { 0.15 + 0.25 * Self.spread($0, 7) }),
                 Phone(name: "lossy", me: arena.ids[0], lag: { 0.3 + 0.2 * Self.spread($0, 3) },
                       drops: { Self.spread($0, 11) < 0.12 })]
            }
            for (pitch, record) in truth {
                plays += 1
                for phone in phones.prefix(2) {
                    XCTAssertEqual(phone.counted[pitch], record.counted, "\(phone.name), pitch \(pitch), seed \(seed)")
                }
                if let lossy = phones[2].counted[pitch] {
                    XCTAssertEqual(lossy, record.counted, "lossy, pitch \(pitch), seed \(seed)")
                }
            }
        }
        print("Spoon Ball runs counted: \(plays) plays")
        XCTAssertGreaterThan(plays, 100)
    }

    // MARK: A batter stepping in

    /// The batter leaves mid at-bat (a ball already called): their teammate steps in at 0 and 0 and gets their own
    /// card with their own hits, the first card gone at once. The pitcher leaving brings no card: it is still the
    /// same at-bat.
    func testANewBatterMidAtBatGetsTheirOwnCard() throws {
        var sim = GameSimulator<B>(playerCount: 4, seed: 6)
        var moments = M()
        var now = 0.0
        moments.receive(sim.publicView(), at: now, playStart: 0)
        let first = try XCTUnwrap(sim.state.batter)
        XCTAssertEqual(moments.shown(at: now + 0.1)?.card.kind, .nowBatting)
        // A wild one, called a ball.
        let pitcher = try XCTUnwrap(sim.state.pitcher)
        try sim.send(.pitch(B.Aim(kind: .simmer, x: B.aimLimit, y: B.aimLimit, accuracy: 1)), as: pitcher)
        var steps = 0
        while !(sim.state.phase == .aim && sim.state.balls == 1), steps < 600 {
            try sim.tick(B.dt)
            now += B.dt
            steps += 1
            moments.receive(sim.publicView(), at: now, playStart: 0)
        }
        XCTAssertEqual(sim.state.balls, 1)
        XCTAssertEqual(sim.state.batter, first)
        XCTAssertNil(moments.shown(at: now + 0.01), "no card for the second pitch of an at-bat")

        // The pitcher leaves: a new pitcher, the same at-bat and count, no card.
        try sim.playerLeft(pitcher)
        now += 0.5
        moments.receive(sim.publicView(), at: now, playStart: 0)
        XCTAssertNotEqual(sim.state.pitcher, pitcher)
        XCTAssertEqual(sim.state.balls, 1)
        XCTAssertNil(moments.shown(at: now + 0.01))

        // The batter leaves: their teammate steps in, 0 and 0, with their own card and hits.
        try sim.playerLeft(first)
        now += 0.5
        let view = sim.publicView()
        let next = try XCTUnwrap(view.batter)
        XCTAssertNotEqual(next, first)
        XCTAssertEqual(view.phase, .aim)
        XCTAssertEqual(view.balls, 0)
        let hits = sim.state.stats[next]?.hits ?? 0
        XCTAssertEqual(view.batterHits, hits, "the new batter's own hits")
        moments.receive(view, at: now, playStart: 0)
        let shown = try XCTUnwrap(moments.shown(at: now + 0.01))
        XCTAssertEqual(shown.card, .nowBatting(batter: next, team: view.battingTeam, hits: hits))
        XCTAssertEqual(shown.moment.start, now)
        XCTAssertEqual(M.text(for: shown.card, me: next, myTeam: nil) { _ in "Ben" }.title, "Your turn to bat")
    }

    // MARK: Back to back

    /// After the inning card has named the half's first batter, that batter's first at-bat brings no now-batting
    /// card straight after (one card, not the same name twice in a row); the next batter gets theirs. A phone
    /// that missed the inning card gets the now-batting card instead, and the game's first batter (no inning card
    /// before them) gets theirs.
    func testTheInningCardIntroducesTheFirstBatter() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 4)
        var aim = sim.publicView()
        XCTAssertEqual(aim.inning, 1)
        var opening = M()
        opening.receive(aim, at: 0, playStart: 0)
        XCTAssertEqual(opening.shown(at: 0.1)?.card.kind, .nowBatting, "the game's first batter")

        aim.half = 1
        aim.runs = [2, 0]
        aim.line = [2]
        var switching = aim
        switching.phase = .switchSides
        switching.phaseSeconds = B.switchSidesSeconds
        var moments = M()
        moments.receive(switching, at: 10, playStart: 0)
        XCTAssertEqual(moments.shown(at: 10.1)?.card,
                       .inningChange(inning: 1, half: 1, runs: [2, 0], batter: aim.batter))
        moments.receive(aim, at: 12.4, playStart: 0)
        XCTAssertNil(moments.shown(at: 12.5), "named already")
        XCTAssertNil(moments.current)
        var next = aim
        next.outs = 1
        moments.receive(next, at: 20, playStart: 0)
        XCTAssertEqual(moments.shown(at: 20.1)?.card.kind, .nowBatting, "the next at-bat")

        var missed = M()
        missed.receive(aim, at: 12.4, playStart: 0)
        XCTAssertEqual(missed.shown(at: 12.5)?.card.kind, .nowBatting, "no inning card here, so this one")
    }

    // MARK: The overlay's clock

    /// The overlay only redraws while a card is up: it sleeps until the next card starts or the one up ends, and
    /// nothing after. A home run's confetti starts with its card and keeps falling after it, until the play is
    /// over here.
    func testTheOverlaySleepsWhenNothingShowsAndConfettiOutlivesTheCard() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 2)
        var moments = M()
        XCTAssertNil(moments.nextChange(after: 0))
        var play = sim.publicView()
        play.phase = .play
        play.call = .inPlay
        let hit = B.HitRecord(kind: .homeRun, speed: 60, launch: 30, spray: 0, hang: 2.0, distance: 110, fielder: 7,
                              fieldX: 0, fieldY: 96, fieldTime: 2.0, runners: [4, -1, -1, -1], runs: 1)
        play.hit = hit
        play.runs = [1, 0]
        moments.receive(play, at: 5, playStart: 5)
        let m = try XCTUnwrap(moments.current)
        XCTAssertEqual(moments.nextChange(after: 5), m.start, "asleep until the card")
        XCTAssertNil(moments.shown(at: 5.1))
        XCTAssertNil(moments.confetti(at: m.start - 0.01))
        XCTAssertEqual(moments.nextChange(after: m.start + 0.1), m.end)
        XCTAssertEqual(moments.confetti(at: m.start + 0.1), m.id)
        XCTAssertNil(moments.nextChange(after: m.end), "nothing to redraw once the card is over")
        XCTAssertNil(moments.shown(at: m.end + 0.5))
        XCTAssertEqual(moments.confetti(at: m.end + 0.5), m.id, "the pieces still falling")
        XCTAssertTrue(moments.takesOverCall(for: play))
        var aim = play
        aim.phase = .aim
        aim.hit = nil
        aim.call = nil
        aim.pitchNumber += 1
        aim.balls = 1
        moments.receive(aim, at: 5 + hit.duration, playStart: 5)
        XCTAssertNil(moments.confetti(at: 5 + hit.duration + 0.1), "swept away by the next phase")
        XCTAssertNil(moments.nextChange(after: 5 + hit.duration))
    }

    // MARK: The batter's own phone

    /// On the batter's own phone the play starts at their swing, before its view arrives. Their home run card is
    /// timed from the swing like the rest of the play: it comes up after the ball lands, is gone before the play
    /// ends on their clock, and the trot ends at home in time, however late the view comes back.
    func testTheBattersOwnHomeRunIsTimedFromTheirSwing() throws {
        for latency in [0.05, 0.15, 0.3] {
            var sim = GameSimulator<B>(playerCount: 2, seed: 11)
            let batter = BaseballClient(me: sim[0])
            let pitcher = BaseballClient(me: sim[1])
            let clock = ManualClock()
            batter.receive(sim.publicView(), at: clock.now())
            pitcher.receive(sim.publicView(), at: clock.now())
            pitcher.resetAimIfNeeded()
            pitcher.pitchKind = .simmer
            pitcher.pressAim(Vec2(0.2, 0.1), at: clock.now())
            let kind = B.PitchKind.simmer
            _ = clock.advance(by: kind.chargeSeconds * pow(kind.sweetSpot, 1 / 1.5) * B.clockRate(sim.publicView()))
            try sim.send(try XCTUnwrap(pitcher.throwPitch(at: clock.now())), as: sim[1])
            for _ in 0..<Int(latency * B.stepRate) { try sim.tick(B.dt) }
            _ = clock.advance(by: latency)
            batter.receive(sim.publicView(), at: clock.now())
            let pitch = try XCTUnwrap(sim.state.pitch)
            while batter.pitchTime(at: clock.now()) < pitch.plateTime {
                try sim.tick(B.dt)
                _ = clock.advance(by: B.dt)
            }
            let swingAt = clock.now()
            let swing = try XCTUnwrap(batter.swing(at: swingAt))
            XCTAssertNotNil(batter.myContact)
            for _ in 0..<Int(latency * B.stepRate) { try sim.tick(B.dt) }
            _ = clock.advance(by: latency)
            try sim.send(swing, as: sim[0])
            _ = clock.advance(by: latency)
            // The host's play, as a solo home run.
            var play = sim.publicView()
            XCTAssertEqual(play.phase, .play)
            let hit = B.HitRecord(kind: .homeRun, speed: 60, launch: 30, spray: 0, hang: 1.6, distance: 110, fielder: 7,
                                  fieldX: 0, fieldY: 96, fieldTime: 1.6, runners: [4, -1, -1, -1], runs: 1)
            play.hit = hit
            play.chance = nil
            play.throwChoice = nil
            play.call = .inPlay
            play.runs[play.half] += 1
            let arrived = clock.now()
            batter.receive(play, at: arrived)
            XCTAssertEqual(batter.playArrival, swingAt, "latency \(latency)")
            let m = try XCTUnwrap(batter.moments.current, "latency \(latency)")
            XCTAssertEqual(m.card, .homeRun(batter: sim[0], team: play.half, runs: 1))
            XCTAssertEqual(m.start, swingAt + B.homeRunClears(hit) + M.homeRunDelay, accuracy: 1e-9)
            XCTAssertGreaterThan(m.start, arrived, "after the view came back")
            XCTAssertLessThanOrEqual(m.end, swingAt + hit.duration - M.endMargin + 1e-9)
            XCTAssertNotNil(batter.moment(at: m.start + 0.5))
            // A watcher's card, timed from when the view reached them, comes up a little later.
            let watcher = BaseballClient(me: sim[1])
            watcher.receive(play, at: arrived + latency)
            let theirs = try XCTUnwrap(watcher.moments.current)
            XCTAssertEqual(theirs.start - m.start, arrived + latency - swingAt, accuracy: 1e-9)
            // The trot: in order, and the batter is home by the time the play is due to end on this phone.
            var last = -1.0
            for k in 0...100 {
                let t = hit.duration * Double(k) / 100
                let s = B.runner(start: 0, end: 4, hit: hit, at: batter.motionTime(at: swingAt + t)).s
                XCTAssertGreaterThanOrEqual(s, last - 1e-9)
                last = s
            }
            XCTAssertEqual(B.runner(start: 0, end: 4, hit: hit, at: batter.motionTime(at: swingAt + hit.duration)).s, 4)
        }
    }

    // MARK: The trot

    /// A home run with the bases loaded, for home runs from low liners to towering flies: every runner jogs at
    /// one steady pace with no backwards step or jump, touches the bases in order, crosses the plate in order
    /// (third, second, first, then the batter), and the batter is home `trotSettle` before the play ends and
    /// stays there; nobody is out.
    func testHomeRunTrotRunsTheBasesInOrder() {
        for hang in [1.5, 1.9, 2.4, 2.9, 3.6] {
            let hit = B.HitRecord(kind: .homeRun, speed: 60, launch: 30, spray: 0, hang: hang, distance: 110,
                                  fielder: 7, fieldX: 0, fieldY: 96, fieldTime: hang, runners: [4, 4, 4, 4], runs: 4)
            let pace = B.trotPace(hit)
            let dt = 1.0 / 240
            var last = [Double](repeating: -1, count: 4)
            var touched = [[Double]](repeating: [], count: 4)
            var t = 0.0
            while t <= hit.duration + 1e-9 {
                for start in 0..<4 {
                    let (s, out) = B.runner(start: start, end: 4, hit: hit, at: t)
                    XCTAssertFalse(out)
                    XCTAssertEqual(s, B.homeRunTrot(start: start, hit: hit, at: t))
                    if last[start] >= 0 {
                        XCTAssertGreaterThanOrEqual(s, last[start], "no step back, runner \(start) at \(t)")
                        XCTAssertLessThanOrEqual(s - last[start], pace * dt + 1e-9, "a steady jog, no jump")
                    }
                    for base in (start + 1)...4 where Double(base) <= s && touched[start].count < base - start {
                        touched[start].append(t)
                    }
                    last[start] = s
                }
                for a in 1..<4 where last[a] < 4 {
                    XCTAssertGreaterThan(last[a], last[a - 1], "runner \(a) stays ahead of runner \(a - 1) at \(t)")
                }
                t += dt
            }
            for start in 0..<4 {
                XCTAssertEqual(touched[start].count, 4 - start, "runner \(start) touches every base to home")
                XCTAssertEqual(touched[start], touched[start].sorted())
            }
            XCTAssertEqual(B.runner(start: 0, end: 4, hit: hit, at: B.trotStart).s, 0, "the batter sets off after the swing")
            XCTAssertEqual(B.trotHome(start: 0, hit: hit), hit.duration - B.trotSettle, accuracy: 1e-9)
            XCTAssertEqual(B.runner(start: 0, end: 4, hit: hit, at: hit.duration - B.trotSettle).s, 4, accuracy: 1e-9)
            XCTAssertEqual(B.runner(start: 0, end: 4, hit: hit, at: hit.duration + 1).s, 4)
            XCTAssertLessThan(B.trotHome(start: 3, hit: hit), B.trotHome(start: 2, hit: hit))
            XCTAssertLessThan(B.trotHome(start: 2, hit: hit), B.trotHome(start: 1, hit: hit))
            XCTAssertLessThan(B.trotHome(start: 1, hit: hit), B.trotHome(start: 0, hit: hit))
            // Where each was as it touched home, by the inverse.
            for start in 0..<4 {
                let home = B.trotHome(start: start, hit: hit)
                XCTAssertEqual(B.homeRunTrot(start: start, hit: hit, at: home), 4, accuracy: 1e-9)
                XCTAssertLessThan(B.homeRunTrot(start: start, hit: hit, at: home - 0.02), 4)
                XCTAssertEqual(B.trotBob(start: start, hit: hit, at: home + 0.1), 0, "still once home")
            }
            XCTAssertTrue(B.staysOnPlate(start: 0, hit: hit))
            XCTAssertFalse(B.staysOnPlate(start: 1, hit: hit))
            XCTAssertEqual(B.trotBob(start: 0, hit: hit, at: 0.2), 0, "no bob in the box")
            // The play lasts the batter's whole trot at the jog (the next pitch waits for it), and the jog is one the
            // scene's runners can draw (`Follower.runner`), so the drawn batter is home with the rules' one.
            XCTAssertEqual(hit.duration, max(min(hang + 2.2, 5), B.homeRunLength), accuracy: 1e-9)
            XCTAssertEqual(hit.duration, B.homeRunLength, accuracy: 1e-9)
            XCTAssertEqual(pace, B.trotJog, accuracy: 1e-9)
            XCTAssertLessThan(pace, Follower.trot.top)
        }
    }
}
