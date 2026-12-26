import Foundation
import GameCore
import RealtimeKit
@testable import Baseball
@testable import PartyBoard
@testable import PerkDuel

/// Messages a run of computer players doesn't send, played out by hand so the recorded shape has them too.
enum WireShapeScripts {
    /// By game id: the views and actions of the scripted plays, each with its root ("public", "action").
    static let plays: [String: () throws -> [(Data, String)]] = [
        "baseball": {
            try spoonBallLayOut() + spoonBallThrowPick() + spoonBallFoulPop() + spoonBallRunning() + spoonBallStick()
                + spoonBallStickBobble() + spoonBallRundown()
        },
        "party-board": { try placematMoments() },
        "splat-pack": { try splatPackFourAtTheTable() },
    ]

    /// Placemat Party's rarer notes and its last minigame, whichever map and luck the recorded match draws: an item found, a trap sprung, a
    /// duel, and people moved by the map.
    static func placematMoments() throws -> [(Data, String)] {
        typealias P = PartyBoard
        let players = [PlayerInfo].sample(3)
        func note(_ happen: (inout P.State, PlayerID, PlayerID) -> Void) throws -> (Data, String) {
            var state = P.initialState(players: players, seed: 7)
            state.mapID = BoardMap.cookout.id
            state.turn = state.active[0]
            state.racers[state.active[0]]?.space = 24
            happen(&state, state.active[0], state.active[1])
            return (try GameCoding.encoder.encode(P.publicView(state)), "public")
        }
        return try [
            note { s, _, _ in _ = P.land(&s) },
            try note { s, me, rival in
                s.traps = [P.Trap(space: 24, owner: rival)]
                _ = P.springTrap(&s, me)
            },
            try note { s, me, rival in _ = P.duel(&s, me, rival) },
            try note { s, me, rival in
                _ = P.duel(&s, me, rival)
                s.clock = (s.duel?.goAt ?? 0) + 0.5
                _ = P.draw(&s, rival, after: 400)
            },
            (try GameCoding.encoder.encode(P.Action.draw(400)), "action"),
            try note { s, _, _ in _ = P.trickGoesOff(&s) },
            try note { s, me, _ in
                s.racers[me]?.itemsUsed = 1
                s.bonuses = [.items]
                _ = P.nextBonus(&s)
            },
            // What can be picked at the shop and from the thief.
            try note { s, me, _ in
                s.racers[me]?.crumbs = 50
                s.meets = [.shop]
                _ = P.carryOn(&s)
            },
            try note { s, me, rival in
                s.racers[me]?.crumbs = 50
                s.racers[rival]?.spoons = 1
                s.meets = [.thief]
                _ = P.carryOn(&s)
            },
            // The garden, where the spoon hides.
            try note { s, me, _ in
                s.mapID = BoardMap.garden.id
                s.racers[me]?.space = 3
                _ = P.liftPot(&s, me)
            },
            // The Cake Climb, and its results with the golden spoon in them.
            try note { s, _, _ in
                _ = P.startClimb(&s)
                P.startMinigamePlay(&s)
            },
            try note { s, _, _ in
                _ = P.startClimb(&s)
                P.startMinigamePlay(&s)
                _ = P.endMinigame(&s)
            },
        ] + ((MinigameKind.pool + [.rollingPin]).flatMap { kind in
            // Every minigame a few seconds in, with something in the air, and what a player alone hears.
            var state = P.initialState(players: players, seed: 7)
            P.begin(kind, &state, intro: 1)
            P.startMinigamePlay(&state)
            func tick(_ times: Int) { for _ in 0..<times { _ = P.tick(&state, elapsed: 0.05) } }
            tick(60)
            if kind != .noodleTug { _ = try P.miniInput(&state, .dash, from: state.active[0]) }
            tick(3)
            return [(try GameCoding.encoder.encode(P.publicView(state)), "public"),
                    (try GameCoding.encoder.encode(P.privateView(state, for: state.active[0])), "private")]
        })
    }

    /// Splat Pack with four at the table: a round on a map's wider cut (`wd`), with a splat on the floor (`k`). The
    /// recorded run is one phone and one computer player, which never plays a wider cut.
    static func splatPackFourAtTheTable() throws -> [(Data, String)] {
        var state = PerkDuel.initialState(players: [PlayerInfo].sample(4), seed: 7)
        state.mapOrder = [.tableEdge]
        state.round = 0
        PerkDuel.startRound(&state)
        guard state.wide, let floor = state.mapBuild.standables.first else { return [] }
        state.patches = [Patch(surface: floor.surface, x: (floor.a.x + floor.b.x) / 2, owner: 0, traits: [])]
        state.phase = .combat
        return [(try GameCoding.encoder.encode(PerkDuel.publicView(state)), "public")]
    }

    /// Spoon Ball on the stick (`ChaseMark.stick`, `CatchAttempt` with a dive, `FieldChance.layoutX`): a player runs
    /// the fielder on the stick toward the ball and dives for it, in the view while the chance or its throw is open
    /// and once the play is settled.
    static func spoonBallStick() throws -> [(Data, String)] {
        typealias B = Baseball
        let players = [PlayerInfo].sample(4)
        for seed in 1...400 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed &* 29 &+ 3)
            var state = B.initialState(players: players, seed: seed, chase: true)
            func send(_ action: B.Action, _ player: PlayerID) throws {
                _ = try B.reduce(&state, .action(action, from: player))
            }
            func tick(to time: Double) throws {
                while B.phaseElapsed(state) < time - 1e-9 { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
            }
            guard let pitcher = state.pitcher, let batter = state.batter else { continue }
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), pitcher)
            guard let pitch = state.pitch else { continue }
            try tick(to: pitch.plateTime + 0.02)
            try send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime, height: pitch.y,
                                    power: Double.random(in: 0.3...1, using: &rng))), batter)
            guard let chance = state.chance, let by = chance.by, chance.cutUntil == nil,
                  B.chaseBandOpens(chance) > 0.6 else { continue }
            var way = chance.point - B.fielderHomes[chance.fielder]
            if way.length < 1e-6 { way = Vec2(0, 1) }
            way = way * (1 / way.length)
            try tick(to: 0.1)
            let mark = B.ChaseMark(pitch: state.pitchNumber, seq: 1, time: 0.1, stick: way)
            try send(.chase(mark), by)
            var out = [(try GameCoding.encoder.encode(B.Action.chase(mark)), "action"),
                       (try GameCoding.encoder.encode(B.publicView(state)), "public")]
            let at = B.chaseBandOpens(chance) + 0.02
            try tick(to: at)
            let dive = B.CatchAttempt(pitch: state.pitchNumber, time: at, dive: way)
            try send(.field(dive), by)
            out.append((try GameCoding.encoder.encode(B.Action.field(dive)), "action"))
            out.append((try GameCoding.encoder.encode(B.publicView(state)), "public"))
            // And the play on the board (with base running it is live until then), the dive and the run on it.
            var steps = 0
            while state.phase == .play, state.run.map({ $0.done == nil }) == true, steps < 900 {
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
                steps += 1
            }
            if state.phase == .play, state.hit != nil {
                out.append((try GameCoding.encoder.encode(B.publicView(state)), "public"))
            }
            return out
        }
        return []
    }

    /// Spoon Ball's bobble on the stick (`FieldChance.misplayX`, `misplayY`, `misplayTouch`): on Pro, the player
    /// running the fielder presses Catch a beat before the window, the glove gets there and doesn't hold it, and the
    /// settled play carries where and how firmly, for every phone to draw the ball off the glove.
    static func spoonBallStickBobble() throws -> [(Data, String)] {
        typealias B = Baseball
        let players = [PlayerInfo].sample(4)
        for seed in 1...400 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed &* 37 &+ 11)
            var state = B.initialState(players: players, seed: seed, chase: true, flight: true)
            state.difficulty = .pro
            func send(_ action: B.Action, _ player: PlayerID) throws {
                _ = try B.reduce(&state, .action(action, from: player))
            }
            func tick(to time: Double) throws {
                while B.phaseElapsed(state) < time - 1e-9 { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
            }
            guard let pitcher = state.pitcher, let batter = state.batter else { continue }
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), pitcher)
            guard let pitch = state.pitch else { continue }
            try tick(to: pitch.plateTime + 0.02)
            try send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime, height: pitch.y,
                                    power: Double.random(in: 0.3...1, using: &rng))), batter)
            guard let chance = state.chance, let by = chance.by, chance.foul != true, !chance.dive, chance.cutUntil == nil,
                  B.chaseBandOpens(chance) > 1 else { continue }
            let at = chance.time - chance.window - 0.05
            try tick(to: at + 0.02)
            let tryIt = B.CatchAttempt(pitch: state.pitchNumber, time: at)
            try send(.field(tryIt), by)
            var steps = 0
            while state.hit == nil, steps < 600 {
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
                steps += 1
            }
            guard state.hit?.chance?.misplayTouch != nil else { continue }
            return [(try GameCoding.encoder.encode(B.publicView(state)), "public")]
        }
        return []
    }

    /// Spoon Ball's lay-out (`FieldChance.layout`): a player runs the fielder just short of the ball and dives for
    /// it, which computer players hardly ever end up doing. A made dive with a throw to pick (`fc.lo` while it is
    /// picked), then a missed one (`h.ch.lo` on the settled play), on the first swings that give them.
    static func spoonBallLayOut() throws -> [(Data, String)] {
        typealias B = Baseball
        var out: [(Data, String)] = []
        var made = false, missed = false
        let players = [PlayerInfo].sample(4)
        for seed in 1...4000 as ClosedRange<UInt64> where !(made && missed) {
            var rng = GameRNG(seed: seed &* 31 &+ 7)
            var state = B.initialState(players: players, seed: seed, chase: true)
            // The batting side's runners are computers' (they choose nothing): a made dive opens the throw pick at
            // once; base running has its own script (`spoonBallRunning`).
            state.bots = Set(state.teams[state.half])
            // First a made dive with runners on (a throw to pick), then a missed one.
            let late = made
            state.bases = late ? 0 : Int.random(in: 1...7, using: &rng)
            func send(_ action: B.Action, _ player: PlayerID) throws {
                _ = try B.reduce(&state, .action(action, from: player))
            }
            func tick(to time: Double) throws {
                while B.phaseElapsed(state) < time - 1e-9 { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
            }
            guard let pitcher = state.pitcher, let batter = state.batter else { continue }
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), pitcher)
            guard let pitch = state.pitch else { continue }
            let early = Double.random(in: -0.12...0.12, using: &rng)
            try tick(to: pitch.plateTime + max(early, 0) + 0.02)
            try send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime + early,
                                    height: pitch.y + Double.random(in: -0.4...0.4, using: &rng),
                                    power: Double.random(in: 0.2...1, using: &rng))), batter)
            guard let chance = state.chance, let by = chance.by, chance.cutUntil == nil,
                  B.chaseBandOpens(chance) > 0.8 else { continue }
            // Held 9 short of the glove spot on the fielder's side until the band opens.
            var back = B.fielderHomes[chance.fielder] - chance.point
            if back.length < 1e-6 { back = Vec2(0, -1) }
            let target = chance.point + back * (9 / back.length)
            let route = stride(from: 0.1, to: B.chaseBandOpens(chance) - 0.01, by: 1 / B.chaseSendRate)
                .enumerated().map { B.ChaseMark(pitch: state.pitchNumber, seq: $0.offset + 1, time: $0.element,
                                                target: target) }
            guard B.laysOut(route: route, chance: chance) else { continue }
            for mark in route {
                try tick(to: mark.time + 0.01)
                try send(.chase(mark), by)
            }
            let at = late ? chance.time + B.layoutWindow + 0.03 : chance.time - 0.03
            try tick(to: at + 0.02)
            let attempt = B.CatchAttempt(pitch: state.pitchNumber, time: at)
            try send(.field(attempt), by)
            if late {
                guard state.hit?.chance?.layout != nil, state.hit?.fielded == false else { continue }
                missed = true
            } else {
                guard state.throwChoice != nil, state.chance?.layout != nil else { continue }
                made = true
            }
            out.append((try GameCoding.encoder.encode(B.Action.field(attempt)), "action"))
            out.append((try GameCoding.encoder.encode(B.publicView(state)), "public"))
        }
        return out
    }

    /// Spoon Ball's foul pop-up (real flight, `FieldChance.foul`): the view waiting on the chance (`fc.fo`), the
    /// view once it is caught (`h.ch.fo`), and the view once nobody caught it (`fl`, the missed chance the phones
    /// draw on). Played with real flight on whatever the build's gate says.
    static func spoonBallFoulPop() throws -> [(Data, String)] {
        typealias B = Baseball
        let players = [PlayerInfo].sample(4)
        for seed in 1...4000 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed &* 13 &+ 3)
            var state = B.initialState(players: players, seed: seed, chase: true, flight: true)
            guard let pitcher = state.pitcher, let batter = state.batter else { continue }
            let y = Double.random(in: -0.8...0.8, using: &rng)
            _ = try B.reduce(&state, .action(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), from: pitcher))
            guard let pitch = state.pitch else { continue }
            let early = Double.random(in: -0.15...0.15, using: &rng)
            while B.phaseElapsed(state) < pitch.plateTime + max(early, 0) + 0.02 - 1e-9 {
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
            }
            // The spoon under the ball: weak contact pops it up, early or late sends it down a line.
            let swing = B.Swing(pitch: pitch.number, time: pitch.plateTime + early,
                                height: pitch.y - Double.random(in: 0...0.35, using: &rng),
                                power: Double.random(in: 0.2...1, using: &rng), x: pitch.x)
            _ = try B.reduce(&state, .action(.swing(swing), from: batter))
            guard state.chance?.foul == true else { continue }
            let waiting = try GameCoding.encoder.encode(B.publicView(state))
            guard let chance = state.chance, let fielder = chance.by else { continue }
            var caught = state
            while B.phaseElapsed(caught) < chance.time - 1e-9 { _ = try B.reduce(&caught, .tick(elapsed: B.dt)) }
            _ = try B.reduce(&caught, .action(.field(B.CatchAttempt(pitch: caught.pitchNumber, time: chance.time)),
                                              from: fielder))
            // With base running the catch is live a beat (a tag-up), then on the board.
            var settling = 0
            while caught.phase == .play, caught.run.map({ $0.done == nil }) == true, settling < 900 {
                _ = try B.reduce(&caught, .tick(elapsed: B.dt))
                settling += 1
            }
            guard caught.hit?.chance?.foul == true else { continue }
            var steps = 0
            while state.chance != nil, steps < 900 {
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
                steps += 1
            }
            guard B.publicView(state).foul != nil else { continue }
            return [(waiting, "public"), (try GameCoding.encoder.encode(B.publicView(caught)), "public"),
                    (try GameCoding.encoder.encode(B.publicView(state)), "public")]
        }
        return []
    }

    /// Spoon Ball's throw pick (`action.throwTo`, then the settled play's `h.tc`, `h.tt` and `h.ta`): a ball fielded
    /// with runners on, caught on time, and a base picked as the window opens. Computer players pick a throw only
    /// now and then (a fielded ball with a throw to pick, then their own sense), so a run can end without one.
    /// Played with real flight on whatever the build's gate says, and the view waiting on the chance sent too, so
    /// real flight's fields (`fc.bl`, `h.ch.bl`, `h.rf`) are in the recorded shape either way.
    static func spoonBallThrowPick() throws -> [(Data, String)] {
        typealias B = Baseball
        let players = [PlayerInfo].sample(4)
        for seed in 1...4000 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed &* 17 &+ 5)
            var state = B.initialState(players: players, seed: seed, chase: true, flight: true)
            state.bases = Int.random(in: 1...7, using: &rng)
            func send(_ action: B.Action, _ player: PlayerID) throws {
                _ = try B.reduce(&state, .action(action, from: player))
            }
            func tick(to time: Double) throws {
                while B.phaseElapsed(state) < time - 1e-9 { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
            }
            guard let pitcher = state.pitcher, let batter = state.batter else { continue }
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), pitcher)
            guard let pitch = state.pitch else { continue }
            let early = Double.random(in: -0.12...0.12, using: &rng)
            try tick(to: pitch.plateTime + max(early, 0) + 0.02)
            try send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime + early,
                                    height: pitch.y + Double.random(in: -0.4...0.4, using: &rng),
                                    power: Double.random(in: 0.2...1, using: &rng))), batter)
            guard let chance = state.chance, let by = chance.by else { continue }
            let waiting = try GameCoding.encoder.encode(B.publicView(state))
            try tick(to: chance.time)
            // (A grounder a person cuts off is scooped by itself, maybe before this: the tap is then turned away.)
            try? send(.field(B.CatchAttempt(pitch: state.pitchNumber, time: chance.time)), by)
            guard let choice = state.throwChoice, let base = choice.targets.last else { continue }
            let pick = B.ThrowAttempt(pitch: state.pitchNumber, base: base, time: choice.opens + 0.25)
            try tick(to: pick.time + 0.02)
            try send(.throwTo(pick), by)
            var steps = 0
            while state.hit == nil, steps < 900 {
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
                steps += 1
            }
            guard state.hit?.throwTo != nil else { continue }
            return [(waiting, "public"), (try GameCoding.encoder.encode(B.Action.throwTo(pick)), "action"),
                    (try GameCoding.encoder.encode(B.publicView(state)), "public")]
        }
        return []
    }

    /// Spoon Ball's rundown (`RunPlay.rundown`, `rp.rd`): a batter who rounded first, went for second and came
    /// back, well short of first when the throw behind gets there, caught between the bags; the view as it starts
    /// and once a rundown throw is in the air. Scripted because whether a recorded computer game happens to have one
    /// depends on how its plays fall (pass 1 of Nov 24 lost it from the recorded game).
    static func spoonBallRundown() throws -> [(Data, String)] {
        typealias B = Baseball
        let players = [PlayerInfo].sample(2)
        var state = B.initialState(players: players, seed: 5, chase: true, running: true, flight: true)
        state.half = 0
        state.bases = 0
        state.outs = 0
        state.phase = .play
        state.phaseStep = 0
        state.step = Int((3.0 / B.dt).rounded())
        var run = B.contactRun(bases: 0, hold: nil)
        run.ballFielder = 3
        run.runners[0] = B.LiveRunner(start: 0, s: 1.6, at: 3.0, target: 1, touched: 1)
        state.run = run
        state.chance = B.FieldChance(fielder: 3, x: 10, y: 30, time: 1, window: 0.3, hang: 0, dive: false)
        state.ifFielded = B.HitRecord(kind: .groundOut, speed: 40, launch: -5, spray: -15, hang: 0, distance: 0,
                                      fielder: 3, fieldX: 10, fieldY: 30, fieldTime: 1, runners: [1, -1, -1, -1],
                                      runs: 0)
        state.throwChoice = B.ThrowChoice(targets: [1], auto: 1, opens: 1.33, window: B.liveThrowWindow,
                                          thrower: state.teams[1][0])
        _ = B.resolveLiveThrow(&state, to: 1, at: 3.0)
        guard let hit = state.hit, let plan = B.throwTimeline(hit), var caught = state.run else { return [] }
        B.judgeArrival(&caught, base: 1, at: plan.caught, hit: hit)
        guard caught.rundown != nil else { return [] }
        state.run = caught
        var out = [(try GameCoding.encoder.encode(B.publicView(state)), "public")]
        // On until the first rundown throw is in the air (its flight and who has it are on the view then).
        var t = plan.caught
        while state.run?.rundown?.thrown == nil, t < plan.caught + 6 {
            t += B.dt
            if var r = state.run {
                B.advanceRundown(&r, at: t, pitch: state.pitchNumber, difficulty: .easy)
                state.run = r
            }
        }
        out.append((try GameCoding.encoder.encode(B.publicView(state)), "public"))
        return out
    }

    /// Spoon Ball's base running (`Baseball.baseRunning`, on here whatever the build), with real flight on: a deep
    /// fly with runners on first and third. The runner on first goes too early (Run) and comes back (Back) before
    /// the catch; after the catch the runner on third tags up (Run), the throw home is picked and called as it gets
    /// there. Every call, and the views of the live play: waiting on the fly, the throw in the air, the call, and
    /// the play on the board.
    static func spoonBallRunning() throws -> [(Data, String)] {
        typealias B = Baseball
        let players = [PlayerInfo].sample(4)
        for seed in 1...4000 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed &* 17 &+ 5)
            var state = B.initialState(players: players, seed: seed, chase: true, running: true, flight: true)
            state.bases = 5
            var out: [(Data, String)] = []
            func send(_ action: B.Action, _ player: PlayerID) throws {
                _ = try B.reduce(&state, .action(action, from: player))
                if case .run = action { out.append((try GameCoding.encoder.encode(action), "action")) }
            }
            func tick(to time: Double) throws {
                while B.phaseElapsed(state) < time - 1e-9 { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
            }
            func view() throws { out.append((try GameCoding.encoder.encode(B.publicView(state)), "public")) }
            guard let pitcher = state.pitcher, let batter = state.batter else { continue }
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), pitcher)
            guard let pitch = state.pitch else { continue }
            let early = Double.random(in: -0.12...0.12, using: &rng)
            try tick(to: pitch.plateTime + max(early, 0) + 0.02)
            try send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime + early,
                                    height: pitch.y + Double.random(in: -0.4...0.4, using: &rng),
                                    power: Double.random(in: 0.2...1, using: &rng))), batter)
            guard let chance = state.chance, chance.hang > 0, chance.time > 1.6, let by = state.run?.by,
                  state.ifFielded?.kind == .flyOut else { continue }
            try view()
            try tick(to: 0.5)
            try send(.run(B.RunCall(pitch: state.pitchNumber, seq: 1, runner: 1, go: true, time: 0.45)), by)
            try tick(to: 0.9)
            try send(.run(B.RunCall(pitch: state.pitchNumber, seq: 2, runner: 1, go: false, time: 0.85)), by)
            guard state.run?.calls == 2 else { continue }
            try view()
            try tick(to: chance.time)
            let catcher = chance.by ?? state.teams[1 - state.half][0]
            try send(.field(B.CatchAttempt(pitch: state.pitchNumber, time: chance.time)), catcher)
            let tag = chance.time + 0.2
            try tick(to: tag + 0.03)
            try send(.run(B.RunCall(pitch: state.pitchNumber, seq: 3, runner: 3, go: true, time: tag)), by)
            guard let choice = state.throwChoice, state.run?.runners.first(where: { $0.start == 3 })?.goal == 4 else {
                continue
            }
            try view()
            try tick(to: choice.opens + 0.1)
            try send(.throwTo(B.ThrowAttempt(pitch: state.pitchNumber, base: 4, time: choice.opens + 0.05)),
                     choice.thrower)
            guard let thrown = state.hit, thrown.throwTo == 4, let plan = B.throwTimeline(thrown) else { continue }
            try view()
            // The call at the plate, made as the ball gets there; then the play on the board.
            try tick(to: plan.arrive + B.runnerTie + 0.05)
            guard state.run?.events?.isEmpty == false else { continue }
            try view()
            while state.phase == .play, state.run?.done == nil, B.phaseElapsed(state) < 30 {
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
            }
            guard state.run?.done != nil else { continue }
            try view()
            return out
        }
        return []
    }
}
