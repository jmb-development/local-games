import Foundation
import GameCore

extension PartyBoard {
    public static func publicView(_ state: State) -> PublicView {
        let seats = state.active.map { id -> SeatView in
            let r = state.racer(id)
            return SeatView(id: id, space: r.space, crumbs: r.crumbs, spoons: r.spoons, items: r.items, buttered: r.buttered, side: r.side)
        }
        var mini: MiniPanel?
        if let m = state.mini, [.miniIntro, .miniPlay, .miniResults].contains(state.phase) {
            let view: MiniView?
            switch state.phase {
            // Everyone in their places behind the card.
            case .miniIntro: view = m.game.view(elapsed: 0, final: false)
            case .miniPlay: view = m.game.view(elapsed: max(0, state.clock - state.miniStart), final: false)
            case .miniResults: view = m.game.view(elapsed: state.miniFrozen, final: true)
            default: view = nil
            }
            mini = MiniPanel(kind: m.kind, seq: state.miniSeq, teams: state.teams, view: view, results: state.miniResults,
                             duration: m.game.duration,
                             tick: state.phase == .miniPlay && m.kind.isRealtime
                                 ? Int(((state.clock - state.miniStart) * ticksPerSecond).rounded()) : nil)
        }
        return PublicView(
            map: state.mapID, round: state.round, totalRounds: state.totalRounds, phase: state.phase, turn: state.turn,
            secs: countdown(state), seats: seats, diceCount: state.diceCount, dice: state.dice, rollSeq: state.rollSeq,
            stepsLeft: state.stepsLeft, usedItem: state.usedItem, path: state.path, pathSeq: state.pathSeq,
            ask: state.phase == .ask ? state.ask : nil,
            duel: state.phase == .duel ? state.duel.map { DuelView(challenger: $0.challenger, rival: $0.rival, isLive: state.clock >= $0.goAt, done: $0.times.keys.sorted { $0.rawValue < $1.rawValue }) } : nil,
            note: state.note, spoons: state.spoonsInSight, pots: state.potsDown, traps: state.traps,
            trickSet: state.trickIn != nil, mini: mini)
    }

    /// Whole seconds on the visible timer (choices and minigames). Changes at most once a second, so a quiet board
    /// is not re-sent every tick.
    static func countdown(_ state: State) -> Int? {
        let left = state.deadline - state.clock
        switch state.phase {
        case .roll, .ask, .miniIntro: return wholeSeconds(left)
        case .miniPlay: return wholeSeconds(left - (state.mini?.kind.isRealtime == true ? 0 : lateInputGrace))
        default: return nil
        }
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        PrivateView(mini: state.phase == .miniPlay || state.phase == .miniResults ? state.mini?.game.privateView(for: player) : nil)
    }
}
