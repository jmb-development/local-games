import Foundation

public extension LessonCatalog {
    /// The ids Placemat Party reports (`PartyBoardView`, `BoardActionBar`).
    enum PartyBoardStep {
        public static let roll = "roll"
        public static let land = "land"
        public static let recipe = "recipe"
        public static let minigame = "minigame"
        public static let placing = "placing"
        public static let forks = "forks"
        public static let bakeOff = "bake-off"
        public static let win = "win"
    }

    /// Placemat Party against an easy computer: rolling, the spaces, the secret recipe, the minigame after each
    /// round (each has its own intro card, and the coach card stays out of the way while it plays), crumbs from
    /// placing, forks, bake-offs and how to win. The computer plays from the first step (the board runs on a
    /// clock, so it would otherwise stand still).
    static let partyBoard: [LessonStep] = [
        LessonStep(PartyBoardStep.roll, "Roll",
                   "On your turn, tap Roll the die. Your character hops that many spaces.",
                   symbol: "dice.fill", computersJoin: true),
        LessonStep(PartyBoardStep.land, "Spaces",
                   "Crumb piles give you crumbs and spills take some. The row at the top says what happened.",
                   symbol: "mappin.and.ellipse"),
        LessonStep(PartyBoardStep.recipe, "Recipe",
                   "Your secret recipe is at the bottom. Collect its three ingredients for a Golden Spoon.",
                   symbol: "list.bullet.rectangle.fill", advance: .next),
        LessonStep(PartyBoardStep.minigame, "Minigame",
                   "Once everyone has moved, you all play a minigame. Its card shows you how.",
                   symbol: "gamecontroller.fill"),
        LessonStep(PartyBoardStep.placing, "Placing",
                   "First place earns 10 crumbs, second 6, and so on. Crumbs pay for ingredients and bake-off bids.",
                   symbol: "medal.fill", advance: .next),
        LessonStep(PartyBoardStep.forks, "Forks",
                   "At a fork, pick a path at the bottom or tap its ringed space. The Sugar Bowl shortcut costs 3 crumbs.",
                   symbol: "arrow.triangle.branch", advance: .next),
        LessonStep(PartyBoardStep.bakeOff, "Bake-offs",
                   "After rounds 4 and 8, everyone bids crumbs in secret. The highest bid wins a Golden Spoon.",
                   symbol: "birthday.cake.fill", advance: .next),
        LessonStep(PartyBoardStep.win, "Win",
                   "Most Golden Spoons after 12 rounds wins. Crumbs break a tie.",
                   symbol: "trophy.fill", advance: .next),
    ]
}
