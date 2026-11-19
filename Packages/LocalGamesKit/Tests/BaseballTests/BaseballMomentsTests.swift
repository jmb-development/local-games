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
                if M.isInputLive(view) { problems.append("\(name): \(shown.id) over live input (\(view.phase)) at \(t)") }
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

    /// Plays a whole game with computer players and feeds every public view to `phones`.
    @MainActor
    func play(skills: [BotSkill], seed: UInt64, phones: (BotArena<B>) -> [Phone]) throws -> (BotArena<B>, [Phone]) {
        let arena = BotArena<B>(skills: skills, seed: seed)
        let all = phones(arena)
        var last = arena.publicView()
        for p in all { p.send(last, at: 0) }
        while arena.result == nil, arena.step(until: 3600) {
            let view = arena.publicView()
            if view != last {
                last = view
                for p in all { p.send(view, at: arena.now) }
            }
            for p in all { p.advance(to: arena.now) }
        }
        XCTAssertNotNil(arena.result)
        for p in all { p.advance(to: arena.now + 5) }
        return (arena, all)
    }

    // MARK: Whole games

    /// Over whole games: on every phone each now-batting, home run and inning card appears exactly once, at the
    /// moment its view arrived there (the home run's from its play's clock), never while input is live, and never
    /// longer than its time; phones on a laggy call see the same cards a lag later; a phone that loses views
    /// skips cards rather than doubling or sticking them; and the trot ends at home on every phone.
    @MainActor
    func testEachMomentShowsOnceAtTheRightTimeOnEveryPhone() async throws {
        var homers = 0, innings = 0, atBats = 0, trots = 0
        for (skills, seed) in [([BotSkill.expert, .expert], UInt64(3)), ([.expert, .hard, .expert, .medium], 8),
                               ([.hard, .expert, .easy], 21), ([.expert, .expert, .expert, .expert], 12),
                               ([.expert, .expert], 30)] {
            let (arena, phones) = try play(skills: skills, seed: seed) { arena in
                [Phone(name: "on time", me: arena.ids[0], lag: { _ in 0 }),
                 Phone(name: "laggy", me: arena.ids[1], lag: { 0.15 + 0.25 * Self.spread($0, 7) }),
                 Phone(name: "lossy", me: arena.ids[0], lag: { 0.3 + 0.2 * Self.spread($0, 3) },
                       drops: { Self.spread($0, 11) < 0.12 })]
            }
            let state = arena.state
            let expected: [M.Kind: Int] = [
                .nowBatting: state.battingOrder.reduce(0, +),
                .homeRun: state.stats.values.reduce(0) { $0 + $1.homeRuns },
                .inningChange: 2 * (state.inning - 1) + state.half,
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
                        let lands = play.playStart + play.hit.hang + M.homeRunDelay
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
                        XCTAssertLessThanOrEqual(counts[kind] ?? 0, expected[kind]!, "\(kind) on the lossy phone")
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
            trots += phones[0].trotsFinished
            XCTAssertEqual(phones[0].trotsFinished, expected[.homeRun]!)
            XCTAssertEqual(phones[1].trotsFinished, expected[.homeRun]!)
        }
        print("Spoon Ball moments: \(atBats) now batting, \(homers) home runs, \(innings) inning cards, \(trots) trots")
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

        // A home run with the bases loaded but the run limit two runs away: two runs count.
        var pitch = view
        pitch.phase = .pitch
        pitch.runs = [3, 1]
        moments.receive(pitch, at: 8, playStart: 0)
        XCTAssertNil(moments.shown(at: 8.1), "the inning card is gone once the side has switched")
        let hit = B.HitRecord(kind: .homeRun, speed: 60, launch: 30, spray: 0, hang: 2.4, distance: 110, fielder: 7,
                              fieldX: 0, fieldY: 96, fieldTime: 2.4, runners: [4, 4, 4, 4], runs: 4)
        var play = pitch
        play.phase = .play
        play.hit = hit
        play.call = .inPlay
        play.runs = [5, 1]
        moments.receive(play, at: 9, playStart: 8.8)
        XCTAssertNil(moments.shown(at: 8.8 + hit.hang), "not before the ball has come down")
        let homer = try XCTUnwrap(moments.shown(at: 8.8 + hit.hang + M.homeRunDelay + 0.01))
        XCTAssertEqual(homer.card, .homeRun(batter: play.batter, team: 0, runs: 2))
        XCTAssertLessThanOrEqual(homer.moment.end, 8.8 + hit.duration - M.endMargin + 1e-9)
        XCTAssertEqual(homer.moment.start, 8.8 + hit.hang + M.homeRunDelay, accuracy: 1e-9)
        XCTAssertEqual(homer.moment.duration, M.homeRunSeconds, accuracy: 1e-9)

        // A very high one still gets its card before the play is over.
        var high = M()
        var tall = hit
        tall.hang = 4.2
        play.hit = tall
        play.pitchNumber += 1
        high.receive(play, at: 0, playStart: 0)
        let late = try XCTUnwrap(high.shown(at: tall.duration - M.endMargin - 0.01))
        XCTAssertEqual(late.moment.duration, M.homeRunShortest, accuracy: 1e-9)
        XCTAssertEqual(late.card, .homeRun(batter: play.batter, team: 0, runs: 4), "no score before it: all four")
    }

    /// Only dead time: a pitch on its way, an open fielding chance and a throw choice are live input.
    func testInputIsLiveOnlyForThePitchTheChanceAndTheThrow() {
        let sim = GameSimulator<B>(playerCount: 2, seed: 1)
        var view = sim.publicView()
        XCTAssertFalse(M.isInputLive(view), "aim: the pitcher takes their time")
        view.phase = .pitch
        XCTAssertTrue(M.isInputLive(view))
        view.phase = .play
        XCTAssertFalse(M.isInputLive(view))
        view.chance = B.FieldChance(fielder: 7, x: 0, y: 60, time: 2, window: 0.3, hang: 2, dive: false)
        XCTAssertTrue(M.isInputLive(view))
        XCTAssertNil(M.identity(of: view), "no card belongs to an open chance")
        view.phase = .switchSides
        view.chance = nil
        XCTAssertFalse(M.isInputLive(view))
        for kind in M.Kind.allCases {
            var probe = view
            probe.phase = kind.phase
            XCTAssertFalse(M.isInputLive(probe), "\(kind)'s phase is dead time")
        }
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

    /// The now-batting card hangs under the top row, clear of every control and the call slot, and above the
    /// pitcher, the ball in the pitcher's hand and the strike zone in the batting shot, on the smallest phone and
    /// on one with a Dynamic Island. (A high Simmer floats up into the band in flight, but the card is long gone by
    /// then: it ends when the pitch view arrives, at the start of the 0.8 s wind-up.)
    func testNowBattingCardIsClearOfThePitchAndTheControls() throws {
        let layouts = [SpoonBallLayout(size: CGSize(width: 667, height: 375)),
                       SpoonBallLayout(size: CGSize(width: 852, height: 393), leading: 59, trailing: 59, bottom: 21)]
        let moundTop = F.boardTop + 1.08
        for layout in layouts {
            let card = SpoonBallMomentLayout.nowBatting(in: layout)
            let size = SIMD2<Float>(Float(layout.size.width), Float(layout.size.height))
            XCTAssertGreaterThanOrEqual(card.minX, layout.leading)
            XCTAssertLessThanOrEqual(card.maxX, layout.size.width - layout.trailing)
            XCTAssertGreaterThan(card.minY, layout.scoreboard.maxY, "under the top row on \(size)")
            for (rect, what) in layout.battingHUD {
                XCTAssertFalse(card.intersects(rect.insetBy(dx: -2, dy: -2)), "over the \(what) on \(size)")
            }
            var points: [(String, SIMD3<Float>)] = [("ball in hand", F.handSpot)]
            let pitcher = F.world(B.fielderHomes[0], height: moundTop)
            points.append(("pitcher's head", pitcher + [0, F.figureHeight, 0]))
            let edge = F.zoneOuter
            for (x, y) in [(-edge, edge), (edge, edge)] { points.append(("zone top", [x, F.zoneY + y, 0])) }
            for (what, p) in points {
                let s = try XCTUnwrap(F.batting.project(p, width: size.x, height: size.y))
                XCTAssertGreaterThan(CGFloat(s.y), card.maxY + 4, "\(what) under the card on \(size)")
            }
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
            // The play's length is the rules' own, unchanged.
            XCTAssertEqual(hit.duration, min(hang + 2.2, 5), accuracy: 1e-9)
        }
    }
}
