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
    var kinds: [Baseball.HitKind: Int] = [:]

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

    var description: String {
        func f(_ x: Double) -> String { String(format: "%.3f", x) }
        return "games \(games), runs/game \(f(runsPerGame)), HR/game \(f(homeRunsPerGame)), HR/BIP \(f(homeRunShare)), "
            + "hits/BIP \(f(hitShare)) (1B \(singles) 2B \(doubles) 3B \(triples)), fouls/contact \(f(foulShare)), "
            + "BIP \(inPlay), K \(strikeouts), BB \(walks), chances/BIP \(f(chancesPerBall)), fielded \(fielded)/\(chances) "
            + "= \(f(catchRate)), foul pop-ups caught \(foulCatches)/\(foulChances)"
    }
}

enum BalanceRun {
    /// `games` two-player games with both seats computers of `skill`, real flight on or off (`flight`).
    static func measure(skill: Double, flight: Bool, games: Int, firstSeed: UInt64 = 1) throws -> BalanceStats {
        var stats = BalanceStats()
        for g in 0..<games {
            let seed = firstSeed &+ UInt64(g)
            var players = [PlayerInfo].sample(2)
            for i in players.indices { players[i].isBot = true }
            var state = Baseball.initialState(players: players, seed: seed &* 7 &+ 1, chase: Baseball.chaseFielding,
                                              flight: flight)
            var bots = players.enumerated().map {
                BaseballBot(me: $0.element.id, skill: BotSkill(level: skill), seed: seed &* 13 &+ UInt64($0.offset))
            }
            var now = 0.0
            var lastCall = -1, lastChance = -1, lastHit = -1, lastFoulMiss = -1
            while !state.finished, now < 3600 {
                now += Baseball.dt
                _ = try Baseball.reduce(&state, .tick(elapsed: Baseball.dt))
                tally(&stats, state, lastCall: &lastCall, lastChance: &lastChance, lastHit: &lastHit,
                      lastFoulMiss: &lastFoulMiss)
                let view = Baseball.publicView(state)
                for i in bots.indices {
                    let ctx = BotContext<Baseball>(me: bots[i].me, players: players, publicView: view,
                                                   privateView: Baseball.PrivateView(),
                                                   localState: Baseball.makeLocalState(me: bots[i].me, players: players),
                                                   skill: bots[i].skill, now: now)
                    for action in bots[i].act(ctx).actions {
                        _ = try Baseball.reduce(&state, .action(action, from: bots[i].me))
                        tally(&stats, state, lastCall: &lastCall, lastChance: &lastChance, lastHit: &lastHit,
                      lastFoulMiss: &lastFoulMiss)
                    }
                }
            }
            guard state.finished else { throw BalanceError.stalled(seed) }
            stats.games += 1
            stats.runs += state.runs.reduce(0, +)
            stats.pitches += state.pitchNumber
        }
        return stats
    }

    enum BalanceError: Error { case stalled(UInt64) }

    private static func tally(_ stats: inout BalanceStats, _ state: Baseball.State, lastCall: inout Int,
                              lastChance: inout Int, lastHit: inout Int, lastFoulMiss: inout Int) {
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
        if let chance = state.chance, lastChance != n {
            lastChance = n
            stats.chances += 1
            if chance.foul == true { stats.foulChances += 1 }
        }
        if state.foulMiss != nil, lastFoulMiss != n {
            lastFoulMiss = n
            stats.fouls += 1
        }
        if let hit = state.hit, lastHit != n {
            lastHit = n
            if hit.fielded == true { stats.fielded += 1 }
            if hit.chance?.foul == true {
                stats.inPlay += 1
                if hit.fielded == true { stats.foulCatches += 1 }
            }
            stats.kinds[hit.kind, default: 0] += 1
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
