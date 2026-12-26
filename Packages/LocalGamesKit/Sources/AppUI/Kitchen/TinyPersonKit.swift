import Foundation
import GameCore
import RealtimeKit

/// What a game dresses its people in, over the look they picked: the shirt's colour, and in a team game the cap, the
/// trousers that follow it, the band and the oven mitt. Platform-free, so a game's kit is checked on Linux.
public struct TinyPersonKit: Hashable, Sendable {
    /// The shirt's colour, and whether it is a team's (a team's cap replaces their own hat).
    public var shirt: HexColor
    public var isTeam: Bool
    /// A cream band round the shirt: a team's cue that is not colour.
    public var band: Bool
    /// The hand that wears an oven mitt, if any.
    public var mitt: ToyFigure.Side?
    /// The player's mark, sewn on the chest (`PlayerTint`'s index).
    public var mark: Int?
    /// Sitting in something that hides the legs, which are then not built.
    public var isSeated: Bool

    public init(shirt: HexColor, isTeam: Bool = false, band: Bool = false, mitt: ToyFigure.Side? = nil, mark: Int? = nil,
                isSeated: Bool = false) {
        self.shirt = shirt
        self.isTeam = isTeam
        self.band = band
        self.mitt = mitt
        self.mark = mark
        self.isSeated = isSeated
    }

    /// A player in their own colour, with their mark: its deep shade, or `isBright` where nothing else near them is that
    /// colour.
    public static func player(_ player: PlayerInfo, isBright: Bool = false, isSeated: Bool = false) -> TinyPersonKit {
        .player(colorIndex: player.colorIndex, isBright: isBright, isSeated: isSeated)
    }
    public static func player(colorIndex: Int, isBright: Bool = false, isSeated: Bool = false) -> TinyPersonKit {
        let index = PlayerTint.wrappedIndex(colorIndex)
        return TinyPersonKit(shirt: (isBright ? PlayerTint(index: index) : PlayerTint(buttonIndex: index)).hex, mark: index, isSeated: isSeated)
    }

    func person(_ look: AvatarLook) -> TinyPerson.Person {
        TinyPerson.Person(look, teamCap: isTeam, band: band, mark: mark, isSeated: isSeated)
    }
    /// Their colours in a 3D scene, or for a drawn picture of them.
    public func colours(_ look: AvatarLook, inScene: Bool = true) -> TinyPaint.Colours {
        .person(look, paint: shirt, team: isTeam, inScene: inScene)
    }
}
