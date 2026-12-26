import Foundation
import GameCore

/// What the 3D board draws, taken from the public view: everything but the countdown and the minigame, so the scene only
/// hears about real changes.
public struct StageInput: Equatable, Sendable {
    public var map: String
    public var round: Int
    public var phase: PartyBoard.Phase
    public var turn: PlayerID?
    public var seats: [PartyBoard.SeatView]
    public var dice: [Int]
    public var diceCount: Int
    public var rollSeq: Int
    public var path: [Int]
    public var pathSeq: Int
    public var ask: PartyBoard.Ask?
    public var duel: PartyBoard.DuelView?
    public var note: PartyBoard.Note?
    public var spoons: [Int]
    public var pots: [Int]?
    public var traps: [PartyBoard.Trap]
    public var trickSet: Bool

    public init(_ view: PartyBoard.PublicView) {
        map = view.map
        round = view.round
        phase = view.phase
        turn = view.turn
        seats = view.seats
        dice = view.dice
        diceCount = view.diceCount
        rollSeq = view.rollSeq
        path = view.path
        pathSeq = view.pathSeq
        ask = view.ask
        duel = view.duel
        note = view.note
        spoons = view.spoons
        pots = view.pots
        traps = view.traps
        trickSet = view.trickSet
    }

    /// Standing by a golden spoon they can't pay for yet: how many crumbs short.
    public func crumbsShort(_ id: PlayerID, on map: BoardMap) -> Int? {
        guard let seat = seats.first(where: { $0.id == id }), seat.crumbs < PartyBoard.spoonPrice,
              spoons.contains(where: { map.spoonStops[$0].space == seat.space }) else { return nil }
        return PartyBoard.spoonPrice - seat.crumbs
    }

    public func space(of id: PlayerID?) -> Int? { id.flatMap { id in seats.first { $0.id == id }?.space } }
}

/// Which shot the board is in, and what it is about. Worked out from the input; a change of shot moves the camera.
public enum StageShotKind: Equatable, Sendable {
    /// The whole map.
    case overview
    /// Someone about to roll, and the road ahead.
    case roll(PlayerID)
    /// Following someone's walk.
    case walk(PlayerID)
    case fork(PlayerID)
    /// Someone at something that stands beside the board: where it is.
    case meeting(PlayerID, SIMD3<Double>)
    /// Two people.
    case pair(PlayerID, PlayerID)
    /// Someone, close.
    case close(PlayerID)
    /// The map's trick going off.
    case trick
    /// The map's gate opening or shutting.
    case gate

    public static func now(_ input: StageInput) -> StageShotKind {
        let map = BoardMap.named(input.map)
        let here = input.space(of: input.turn)
        func stop(_ stops: [BoardMap.Stop], at space: Int?) -> SIMD3<Double>? { stops.first { $0.space == space }?.position }
        switch input.phase {
        case .opening, .rush, .miniIntro, .miniPlay, .miniResults:
            return .overview
        case .finale, .finished:
            let first = input.seats.max { ($0.spoons, $0.crumbs) < ($1.spoons, $1.crumbs) }
            return first.map { .close($0.id) } ?? .overview
        case .roll:
            return input.turn.map { .roll($0) } ?? .overview
        case .rolling:
            return input.turn.map { .close($0) } ?? .overview
        case .moving:
            return input.turn.map { .walk($0) } ?? .overview
        case .ask:
            guard let me = input.turn, let ask = input.ask else { return .overview }
            switch ask.kind {
            case .fork: return .fork(me)
            case .duel: return .close(me)
            case .spoon: return .meeting(me, stop(input.spoons.map { map.spoonStops[$0] }, at: here) ?? map[here ?? 0].position)
            case .shop: return .meeting(me, stop(map.shops, at: here) ?? map[here ?? 0].position)
            case .thief: return .meeting(me, stop(map.thieves, at: here) ?? map[here ?? 0].position)
            }
        case .duel:
            return input.duel.map { .pair($0.challenger, $0.rival) } ?? .overview
        case .event:
            guard let note = input.note else { return input.turn.map { .close($0) } ?? .overview }
            switch note.moment {
            case .trick: return .trick
            case .gate: return .gate
            case .trickSet: return .overview
            case .duel, .swap:
                if let a = note.player, let b = note.other { return .pair(a, b) }
            case .spoon, .pot:
                if let me = note.player, let at = stop(map.spoonStops, at: note.space) { return .meeting(me, at) }
            case .theft, .spoonTheft:
                if let me = note.player, let den = map.thieves.first { return .meeting(me, den.position) }
            default: break
            }
            return note.player.map { .close($0) } ?? .overview
        }
    }
}

/// A player's info (or a stand-in for someone who left).
func partyPlayer(_ id: PlayerID, in players: [PlayerInfo]) -> PlayerInfo {
    players.first { $0.id == id } ?? PlayerInfo(id: id, name: "Player who left", colorIndex: 0)
}
