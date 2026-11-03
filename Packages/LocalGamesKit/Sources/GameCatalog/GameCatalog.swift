import GameCore
import TicTacToe
import CrazyEights
import Cheat
import HoldEm
import Werewolf
import Racing
import MemoryMatch
import Reflex
import Chess
import Sketch
import Minefield
import WhoSaidIt
import Bumper
import PerkDuel
import PartyBoard
import Baseball
import Football

/// Every game the app offers, in the order the home screen shows them.
public enum GameCatalog {
    public static let all: [AnyGame] = [
        AnyGame(CrazyEights.self),
        AnyGame(Cheat.self),
        AnyGame(HoldEm.self),
        AnyGame(Werewolf.self),
        AnyGame(PartyBoard.self),
        AnyGame(Sketch.self),
        AnyGame(Minefield.self),
        AnyGame(WhoSaidIt.self),
        AnyGame(Racing.self),
        AnyGame(Bumper.self),
        AnyGame(PerkDuel.self),
        AnyGame(Baseball.self),
        AnyGame(Football.self),
        AnyGame(Reflex.self),
        AnyGame(MemoryMatch.self),
        AnyGame(Chess.self),
        AnyGame(TicTacToe.self),
    ]

    public static func game(id: String) -> AnyGame? { all.first { $0.id == id } }
}
