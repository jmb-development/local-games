import XCTest
import GameCore
import Cards
import MentalPoker
@testable import HoldEm

typealias Sim = GameSimulator<HoldEm>

/// A simulator on the fast 128-bit test group.
func makeSim(_ players: Int, seed: UInt64 = 42) -> Sim {
    HoldEm.configuration = .fast
    return Sim(playerCount: players, seed: seed)
}

enum Policy {
    /// Check when possible, otherwise call.
    case passive
    /// Shove every time.
    case shove
    /// Anything else.
    case custom((HoldEm.PublicView, LegalActions) -> HoldEm.Action)
}

extension GameSimulator where G == HoldEm {
    var host: PlayerID { self[0] }
    var phase: HoldEm.Phase { publicView().phase }

    func hole(_ player: PlayerID) -> [Card]? {
        localState(for: player).holeCards(for: state.deck?.handID)
    }

    /// The truth for a deck position, computed from every player's secret keys (test-only omniscience).
    func truth(position: Int) -> Card? {
        guard let deck = state.deck else { return nil }
        let group = deck.group
        var product = BigUInt(1)
        for id in deck.players {
            guard let secrets = localState(for: PlayerID(id)).deckClient.secrets else { return nil }
            product = (product * secrets.cardKeys[position]) % group.pMinusOne
        }
        guard let inverse = product.modInverse(group.pMinusOne) else { return nil }
        let plain = deck.deck[position].modPow(inverse, group.p)
        return CardEncoding.decode(plain, in: group).flatMap { Card(index: $0) }
    }

    mutating func deal() throws { try send(.deal, as: host) }

    /// Plays the current hand with `policy` until the pot is awarded (or the game ends).
    mutating func playHand(_ policy: Policy = .passive, maxActions: Int = 200) throws {
        for _ in 0..<maxActions {
            let view = publicView()
            if [.handComplete, .waiting, .verifying, .gameOver].contains(view.phase) || isOver { return }
            if view.actor == nil, state.runOut, scheduledTick != nil {
                try fireScheduledTick()   // the pause between run-out streets
                continue
            }
            guard let actor = view.actor, let legal = view.legal else {
                XCTFail("Hand stuck in \(view.phase) (\(view.progressText ?? "-"))")
                return
            }
            let action: HoldEm.Action
            switch policy {
            case .passive: action = legal.canCheck ? .check : .call
            case .shove: action = legal.canRaise ? .allIn : (legal.canCheck ? .check : .call)
            case let .custom(f): action = f(view, legal)
            }
            try send(action, as: actor)
        }
        XCTFail("Hand did not finish")
    }

    /// Fires the pauses of an all-in run-out until the hand is decided.
    mutating func runOut() throws {
        for _ in 0..<8 where state.runOut && phase.isBetting && scheduledTick != nil { try fireScheduledTick() }
    }

    /// handComplete → verifying → (keys published) → waiting.
    mutating func finishHandAndVerify() throws {
        if phase == .handComplete { try fireScheduledTick() }
    }
}
