import Foundation
import GameCore

extension PartyBoard {
    public static func publicView(_ state: State) -> PublicView {
        let seats = state.active.map { id -> SeatView in
            let r = state.racer(id)
            return SeatView(id: id, space: r.space, crumbs: r.crumbs, spoons: r.spoons, recipe: r.collected.count)
        }
        var mini: MiniPanel?
        if let m = state.mini, [.miniIntro, .miniPlay, .miniResults].contains(state.phase) {
            let elapsed = max(0, state.clock - state.miniStart)
            let view: MiniView?
            switch state.phase {
            case .miniPlay: view = m.game.view(elapsed: elapsed, final: false)
            case .miniResults: view = m.game.view(elapsed: state.miniFrozen, final: true)
            default: view = nil
            }
            mini = MiniPanel(kind: m.kind, seq: state.miniSeq, view: view, results: state.miniResults,
                             duration: m.game.duration)
        }
        var bake: BakePanel?
        if state.phase == .bakeOff || state.phase == .bakeResults {
            bake = BakePanel(stake: state.stake, isGrand: state.stake > bakeOffStake,
                             bidders: state.active.filter { state.bids[$0] != nil },
                             result: state.phase == .bakeResults ? state.bakeResult : nil)
        }
        return PublicView(
            round: state.round, totalRounds: totalRounds, phase: state.phase, turn: state.turn,
            secs: countdown(state), seats: seats, die: state.die, rollSeq: state.rollSeq, path: state.path,
            pathSeq: state.pathSeq, forkOptions: state.phase == .fork ? forkOptions(state) : nil,
            note: state.note?.publicVersion, jar: state.jar, mini: mini, bake: bake,
            awards: state.phase == .awards || state.phase == .finished ? (state.awards.isEmpty ? nil : state.awards) : nil)
    }

    /// Whole seconds on the visible timer: decisions (roll, fork, standoff, bid) and minigame play. Changes at
    /// most once a second, so a quiet board is not re-sent every tick.
    static func countdown(_ state: State) -> Int? {
        let left = state.deadline - state.clock
        switch state.phase {
        case .roll, .fork, .duel, .bakeOff:
            return wholeSeconds(left)
        case .miniPlay:
            let grace = state.mini?.kind.isRealtime == true ? 0 : lateInputGrace
            return wholeSeconds(left - grace)
        case .miniIntro:
            return wholeSeconds(left)
        default:
            return nil
        }
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        let r = state.racer(player)
        var mini: MiniPrivate?
        if state.phase == .miniPlay || state.phase == .miniResults {
            mini = state.mini?.game.privateView(for: player)
        }
        // My own toast with its secret lines (the public one only says "collected an ingredient").
        let note = state.note.flatMap { $0.player == player && $0.hasSecrets ? $0 : nil }
        return PrivateView(recipe: r.recipe, collected: r.collected, crumbs: r.crumbs,
                           myBid: state.phase == .bakeOff || state.phase == .bakeResults ? state.bids[player] : nil,
                           mini: mini, note: note)
    }
}
