import Foundation
import GameCore
import RealtimeKit
@testable import Baseball

/// Whole bot games played headlessly (a host loop like the real one: 30 Hz ticks, every bot acting on each), all
/// seats at one skill, tallying what the balance of the game is judged by: runs a game, home runs, what contact
/// turns into (strikeouts left out), and how often a fielding chance is taken.
struct BalanceStats: CustomStringConvertible {
    var games = 0
    var runs = 0
    var pitches = 0
    var strikeouts = 0
    var walks = 0
    /// Every swing that met the ball: fouls and balls in play.
    var contacts = 0
    var fouls = 0
    var inPlay = 0
    var hits = 0
    var homeRuns = 0
    var singles = 0, doubles = 0, triples = 0
    var outsInPlay = 0
    var chances = 0
    var fielded = 0
    /// Foul pop-ups a fielder could get to (real flight, `FieldChance.foul`), and how many were caught. They count
    /// among the chances; caught, as an out in play (as a foul out counts as a ball in play in real baseball);
    /// missed, as a foul.
    var foulChances = 0
    var foulCatches = 0
    /// Ground-ball chances (on the ground, fair) and how many were fielded cleanly.
    var groundChances = 0
    var groundFielded = 0
    /// Of those, the ones an outfielder had (ground balls through for a hit, cut off by a person, `groundHitChance`).
    var outfieldChances = 0
    var outfieldFielded = 0
    /// Balls in play that stayed on the ground (no hang), and the hits among them.
    var groundBalls = 0
    var groundHits = 0
    var kinds: [Baseball.HitKind: Int] = [:]
    /// Double-play chances: a ground ball an infielder (or the pitcher or catcher) fields cleanly with a runner on
    /// first and fewer than two outs, and what came of them: turned two, the batter out at first with the runner
    /// moving up, the lead runner forced out, everyone safe on a late throw, or the batter beating the throw (an
    /// infield single).
    var doublePlayChances = 0
    var doublePlays = 0
    var groundOutsAdvancing = 0
    var forceOuts = 0
    var fieldersChoices = 0
    var infieldSingles = 0
    /// The bases and outs before the ball in play settled, for the double-play chances.
    var playBases = 0
    var playOuts = 0

    var runsPerGame: Double { Double(runs) / Double(max(games, 1)) }
    var homeRunsPerGame: Double { Double(homeRuns) / Double(max(games, 1)) }
    /// Home runs per ball in play.
    var homeRunShare: Double { Double(homeRuns) / Double(max(inPlay, 1)) }
    /// Hits per ball in play.
    var hitShare: Double { Double(hits) / Double(max(inPlay, 1)) }
    /// Fouls per contact.
    var foulShare: Double { Double(fouls) / Double(max(contacts, 1)) }
    var catchRate: Double { Double(fielded) / Double(max(chances, 1)) }
    var chancesPerBall: Double { Double(chances) / Double(max(inPlay, 1)) }
    /// Double plays per double-play chance.
    var doublePlayRate: Double { Double(doublePlays) / Double(max(doublePlayChances, 1)) }

    var description: String {
        func f(_ x: Double) -> String { String(format: "%.3f", x) }
        return "games \(games), runs/game \(f(runsPerGame)), HR/game \(f(homeRunsPerGame)), HR/BIP \(f(homeRunShare)), "
            + "hits/BIP \(f(hitShare)) (1B \(singles) 2B \(doubles) 3B \(triples)), fouls/contact \(f(foulShare)), "
            + "BIP \(inPlay), K \(strikeouts), BB \(walks), chances/BIP \(f(chancesPerBall)), fielded \(fielded)/\(chances) "
            + "= \(f(catchRate)), foul pop-ups caught \(foulCatches)/\(foulChances), double-play chances "
            + "\(doublePlayChances): DP \(doublePlays) = \(f(doublePlayRate)), ground out advancing "
            + "\(groundOutsAdvancing), force out \(forceOuts), fielder's choice \(fieldersChoices), infield single "
            + "\(infieldSingles), grounders fielded \(groundFielded)/\(groundChances) (outfield \(outfieldFielded)/\(outfieldChances)), ground-ball hits \(groundHits)/\(groundBalls)"
    }
}

enum BalanceRun {
    /// `games` two-player games with both seats computers of `skill`, real flight on or off (`flight`).
    /// `person`: the first seat is played as a person (not a computer: the host gives it a person's fielding and
    /// throws), still by the bot (`BaseballBot` plays a person's controls the way a child would), at
    /// `personSkill` (default `skill`). `fielding`: tally only the plays where that team fields (0 the first seat's,
    /// 1 the second's); the runs are then the other team's.
    static func measure(skill: Double, flight: Bool, games: Int, firstSeed: UInt64 = 1, person: Bool = false,
                        personSkill: Double? = nil, fielding: Int? = nil, difficulty: SpoonBallDifficulty = .easy,
                        personIdle: Bool = false) throws -> BalanceStats {
        var stats = BalanceStats()
        for g in 0..<games {
            let seed = firstSeed &+ UInt64(g)
            var players = [PlayerInfo].sample(2)
            for i in players.indices { players[i].isBot = !(person && i == 0) }
            var state = Baseball.initialState(players: players, seed: seed &* 7 &+ 1, chase: Baseball.chaseFielding,
                                              flight: flight)
            state.difficulty = difficulty
            var bots = players.enumerated().map {
                BaseballBot(me: $0.element.id, skill: BotSkill(level: $0.offset == 0 && person ? personSkill ?? skill : skill),
                            seed: seed &* 13 &+ UInt64($0.offset))
            }
            var now = 0.0
            var lastCall = -1, lastChance = -1, lastHit = -1, lastFoulMiss = -1
            while !state.finished, now < 3600 {
                now += Baseball.dt
                _ = try Baseball.reduce(&state, .tick(elapsed: Baseball.dt))
                if fielding.map({ 1 - state.half == $0 }) ?? true { tally(&stats, state, lastCall: &lastCall, lastChance: &lastChance, lastHit: &lastHit,
                      lastFoulMiss: &lastFoulMiss) }
                let view = Baseball.publicView(state)
                for i in bots.indices {
                    let ctx = BotContext<Baseball>(me: bots[i].me, players: players, publicView: view,
                                                   privateView: Baseball.PrivateView(),
                                                   localState: Baseball.makeLocalState(me: bots[i].me, players: players),
                                                   skill: bots[i].skill, now: now)
                    for action in bots[i].act(ctx).actions {
                        // A person who never touches the stick: the phone's opening let-go goes, no push does (the
                        // fielders' automatic first move alone).
                        if personIdle, i == 0, case .chase(let mark) = action,
                           mark.stick.map({ $0.length > 1e-9 }) ?? true { continue }
                        _ = try Baseball.reduce(&state, .action(action, from: bots[i].me))
                        guard fielding.map({ 1 - state.half == $0 }) ?? true else { continue }
                        tally(&stats, state, lastCall: &lastCall, lastChance: &lastChance, lastHit: &lastHit,
                              lastFoulMiss: &lastFoulMiss)
                    }
                }
            }
            guard state.finished else { throw BalanceError.stalled(seed) }
            stats.games += 1
            stats.runs += fielding.map { state.runs[1 - $0] } ?? state.runs.reduce(0, +)
            stats.pitches += state.pitchNumber
        }
        return stats
    }

    enum BalanceError: Error { case stalled(UInt64) }

    private static func tally(_ stats: inout BalanceStats, _ state: Baseball.State, lastCall: inout Int,
                              lastChance: inout Int, lastHit: inout Int, lastFoulMiss: inout Int) {
        // The board before the ball in play settles (`applyHit` moves the runners as it puts the play up).
        // (A live play, base running, is on the board only once it is settled: `runDone`.)
        let settled = state.run == nil || state.runDone
        if state.hit == nil || !settled {
            stats.playBases = state.bases
            stats.playOuts = state.outs
        }
        guard state.phase == .play else { return }
        let n = state.pitchNumber
        if let call = state.call, lastCall != n {
            lastCall = n
            switch call {
            case .foul:
                stats.contacts += 1
                stats.fouls += 1
            case .strikeout: stats.strikeouts += 1
            case .walk: stats.walks += 1
            case .inPlay:
                stats.contacts += 1
                // A foul pop-up's chance: in play only if it is caught (below), a foul if it isn't.
                if state.chance?.foul != true { stats.inPlay += 1 }
            default: break
            }
        }
        // A fielding chance (a live play's pick-up of a loose ball is no chance: its window is 0).
        if let chance = state.chance, chance.window > 0, lastChance != n {
            lastChance = n
            stats.chances += 1
            if chance.foul == true { stats.foulChances += 1 }
            if chance.hang <= 0, chance.foul != true {
                stats.groundChances += 1
                if chance.fielder > 5 { stats.outfieldChances += 1 }
            }
        }
        if state.foulMiss != nil, lastFoulMiss != n {
            lastFoulMiss = n
            stats.fouls += 1
        }
        if let hit = state.hit, lastHit != n, settled {
            lastHit = n
            if hit.fielded == true { stats.fielded += 1 }
            if hit.fielded == true, let c = hit.chance, c.hang <= 0, c.foul != true {
                stats.groundFielded += 1
                if c.fielder > 5 { stats.outfieldFielded += 1 }
            }
            if hit.chance?.foul == true {
                stats.inPlay += 1
                if hit.fielded == true { stats.foulCatches += 1 }
            }
            stats.kinds[hit.kind, default: 0] += 1
            if stats.playBases & 1 != 0, stats.playOuts < 2, hit.fielder <= 5, hit.chance?.foul != true {
                switch hit.kind {
                case .doublePlay where hit.hang == 0:
                    stats.doublePlayChances += 1
                    stats.doublePlays += 1
                case .groundOut:
                    stats.doublePlayChances += 1
                    stats.groundOutsAdvancing += 1
                case .forceOut:
                    stats.doublePlayChances += 1
                    stats.forceOuts += 1
                case .fieldersChoice:
                    stats.doublePlayChances += 1
                    stats.fieldersChoices += 1
                case .single where hit.chance == nil:
                    stats.doublePlayChances += 1
                    stats.infieldSingles += 1
                default: break
                }
            }
            if hit.hang <= 0, hit.chance?.foul != true {
                stats.groundBalls += 1
                if [.single, .double, .triple].contains(hit.kind) { stats.groundHits += 1 }
            }
            switch hit.kind {
            case .single: stats.singles += 1; stats.hits += 1
            case .double: stats.doubles += 1; stats.hits += 1
            case .triple: stats.triples += 1; stats.hits += 1
            case .homeRun: stats.homeRuns += 1; stats.hits += 1
            default: stats.outsInPlay += 1
            }
        }
    }
}
