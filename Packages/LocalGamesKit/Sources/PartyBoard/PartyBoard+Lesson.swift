import Foundation
import GameCore
import AppUI

// Learn (`LessonCatalog.partyBoard`): what the board shows has been done, for the steps that are watched rather
// than tapped. Rolling is reported by the Roll button itself (`BoardActionBar`).

extension PartyBoard.PublicView {
    /// The lesson steps `me` has done as of this view: my piece has landed and its space is showing, or a
    /// minigame has been played (its results are up). A report only counts for the step showing, so the view
    /// sends these whenever they or the step change.
    public func lessonReports(me: PlayerID) -> [String] {
        var done: [String] = []
        if phase == .event && turn == me { done.append(LessonCatalog.PartyBoardStep.land) }
        if phase == .miniResults { done.append(LessonCatalog.PartyBoardStep.minigame) }
        return done
    }

    /// The coach card steps aside while a minigame's intro card and play fill the screen (they teach themselves).
    public var hidesLessonCoach: Bool { phase == .miniIntro || phase == .miniPlay }
}
