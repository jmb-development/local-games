#if DEBUG
import Foundation
import GameCore
import RealtimeKit

/// Test builds only: matches that start in the middle of something, to look at one moment of the board without playing up
/// to it. `-LGDebugScreen play:party-board:<name>` starts the app in one (docs/SCREENSHOTS.md).
extension PartyBoard {
    public enum Staging: String, CaseIterable, Sendable {
        /// Your turn, with items in hand.
        case turn
        /// At the fork by the sink.
        case fork
        /// At the pantry.
        case shop
        /// On the shelf with the Mouse.
        case mouse
        /// Buying the golden spoon.
        case spoon
        /// The sink flooding with people on the bridge.
        case flood
        /// A duel.
        case duel
        /// The rush being announced over the whole map.
        case rush
        /// A minigame's own screen.
        case crumbs, pan, peas, tug, laps, icing, kickoff, pin, cake
        /// The cookout: your turn, at the fork by the grill, on the cooler, the lid coming down and the coals flaring.
        case cookout, grill, raccoon, lid, flare
        /// The garden: your turn, at the pot with the spoon under it, up with the Magpie and the hose going off.
        case garden, pot, magpie, hose
        /// How a minigame went.
        case results
        /// A bonus spoon, and the end.
        case bonus, finale
    }

    /// The match `players` are in at `staging`, `me` being the first of them.
    public static func staged(_ staging: Staging, players: [PlayerInfo], seed: UInt64 = 5) -> State {
        var s = freshState(players: players, seed: seed, settings: GameSetting.withLesson([:]))
        guard let me = s.active.first else { return s }
        let others = Array(s.active.dropFirst())
        let spaces = [24, 13, 2, 28, 19], crumbs = [7, 21, 9, 3, 12], spoons = [1, 2, 0, 1, 0]
        for (k, id) in others.enumerated() {
            s.racers[id]?.space = spaces[k % spaces.count]
            s.racers[id]?.crumbs = crumbs[k % crumbs.count]
            s.racers[id]?.spoons = spoons[k % spoons.count]
            s.racers[id]?.items = [[.butter], [.mitt, .trap], [.swap]][k % 3]
        }
        s.round = 4
        s.traps = others.prefix(1).map { Trap(space: 14, owner: $0) }
        s.racers[me]?.space = 9
        s.racers[me]?.crumbs = 24
        s.racers[me]?.spoons = 1
        s.racers[me]?.items = [.doubleDice, .cup]
        s.turn = me
        if [.cookout, .grill, .raccoon, .lid, .flare].contains(staging) {
            s.mapID = BoardMap.cookout.id
            for (k, id) in others.enumerated() { s.racers[id]?.space = [25, 14, 3, 30, 20][k % 5] }
            s.traps = others.prefix(1).map { Trap(space: 13, owner: $0) }
            s.racers[me]?.space = 10
            s.round = 2
        }
        if [.garden, .pot, .magpie, .hose].contains(staging) {
            s.mapID = BoardMap.garden.id
            for (k, id) in others.enumerated() { s.racers[id]?.space = [24, 13, 3, 28, 20][k % 5] }
            s.traps = others.prefix(1).map { Trap(space: 14, owner: $0) }
            s.racers[me]?.space = 4
            s.spoons = [1]
            s.lifted = [0]
        }
        switch staging {
        case .garden: setPhase(&s, .roll, for: rollTimeout)
        case .pot: arrive(me, from: 6, steps: 3, &s)
        case .magpie:
            s.racers[me]?.crumbs = 38
            arrive(me, from: 30, steps: 4, &s)
        case .hose:
            s.racers[me]?.space = 25
            s.trickIn = 0
            _ = trickGoesOff(&s)
        case .cookout: setPhase(&s, .roll, for: rollTimeout)
        case .grill: arrive(me, from: 11, steps: 5, &s)
        case .raccoon:
            s.racers[me]?.crumbs = 38
            arrive(me, from: 32, steps: 3, &s)
        case .lid, .flare:
            s.racers[me]?.space = 24
            if staging == .lid {
                s.round = 3
                _ = beginRound(&s)
            } else {
                s.trickIn = 0
                _ = trickGoesOff(&s)
            }
        case .turn: setPhase(&s, .roll, for: rollTimeout)
        case .fork: arrive(me, from: 9, steps: 3, &s)
        case .shop: arrive(me, from: 5, steps: 3, &s)
        case .mouse:
            s.racers[me]?.crumbs = 38
            arrive(me, from: 33, steps: 2, &s)
        case .spoon:
            arrive(me, from: 15, steps: 3, &s)
            _ = buySpoon(&s, me)
        case .flood:
            s.racers[me]?.space = 23
            s.trickIn = 0
            _ = trickGoesOff(&s)
        case .duel:
            s.racers[me]?.space = 8
            _ = duel(&s, me, others[0])
        case .rush:
            s.round = s.totalRounds - 3
            _ = nextRound(&s)
        case .crumbs: stage(.crumbGrab, &s)
        case .pan: stage(.plateShove, &s)
        case .peas: stage(.peaDodge, &s)
        case .tug: stage(.noodleTug, &s)
        case .laps: stage(.lapDash, &s)
        case .icing: stage(.icingSplat, &s)
        case .kickoff: stage(.kickOff, &s)
        case .pin: stage(.rollingPin, &s)
        case .cake:
            stage(.cakeClimb, &s)
            for id in s.active { _ = try? miniInput(&s, .stick(Vec2(0, -1), seq: 0), from: id) }
            for _ in 0..<70 where s.phase == .miniPlay { _ = tick(&s, elapsed: 0.05) }
        case .bonus:
            s.turn = nil
            s.racers[me]?.minigameWins = 4
            s.bonuses = [.minigames]
            _ = nextBonus(&s)
        case .results:
            stage(.crumbGrab, &s)
            for _ in 0..<600 where s.phase == .miniPlay { _ = tick(&s, elapsed: 0.05) }
        case .finale:
            s.round = s.totalRounds
            s.racers[me]?.spoons = 3
            s.turn = nil
            _ = nextBonus(&s)
        }
        // The board waits to be looked at. Minigames play on.
        if s.phase != .miniPlay { s.deadline += 3600 }
        return s
    }

    /// Sends `me` off from `space` with `steps` to go and waits for what they meet.
    private static func arrive(_ me: PlayerID, from space: Int, steps: Int, _ s: inout State) {
        s.racers[me]?.space = space
        s.stepsLeft = steps
        s.dice = [steps]
        s.rollSeq = 1
        _ = carryOn(&s)
        for _ in 0..<200 where s.phase == .moving { _ = tick(&s, elapsed: 0.05) }
    }

    /// Straight into `kind`'s play, Noodle Tug and Kick-Off two against two when there are four.
    private static func stage(_ kind: MinigameKind, _ s: inout State) {
        s.turn = nil
        s.miniSeq = 1
        s.teams = (kind == .noodleTug || kind == .kickOff) && s.active.count == 4 ? [Array(s.active.prefix(2)), Array(s.active.suffix(2))] : nil
        if kind == .rollingPin, let last = s.active.last { s.teams = [[last], s.active.dropLast()] }
        s.mini = MiniState(kind: kind, players: s.active, teams: s.teams, rng: &s.rng)
        startMinigamePlay(&s)
    }
}
#endif
