import Foundation

public extension LessonCatalog {
    /// The ids Placemat Party reports (`PartyBoardView`, `BoardTray`).
    enum PartyBoardStep {
        public static let roll = "roll"
        public static let land = "land"
        public static let spoon = "spoon"
        public static let minigame = "minigame"
        public static let placing = "placing"
        public static let items = "items"
        public static let forks = "forks"
        public static let win = "win"
    }

    /// Placemat Party against an easy computer: rolling, the spaces, the golden spoon, the minigame after each round (each
    /// has its own card, and the coach card stays out of the way while it plays), crumbs from placing, items, forks and
    /// how to win. The computer plays from the first step (the board runs on a clock, so it would otherwise stand still).
    static let partyBoard: [LessonStep] = [
        LessonStep(PartyBoardStep.roll, "Roll",
                   "On your turn, tap Roll. Your character hops that many spaces.",
                   symbol: "dice.fill", computersJoin: true),
        LessonStep(PartyBoardStep.land, "Spaces",
                   "Cookies give you crumbs and jam spills take some. The row at the top says what happened.",
                   symbol: "mappin.and.ellipse"),
        LessonStep(PartyBoardStep.spoon, "Golden spoon",
                   "Reach the golden spoon with 20 crumbs and you can buy it. Then it moves somewhere else.",
                   symbol: "fork.knife", advance: .next),
        LessonStep(PartyBoardStep.minigame, "Minigame",
                   "Once everyone has moved, you all play a minigame. Its card shows you how.",
                   symbol: "gamecontroller.fill"),
        LessonStep(PartyBoardStep.placing, "Placing",
                   "First place earns 10 crumbs, second 6, and so on. Crumbs buy golden spoons and items.",
                   symbol: "medal.fill", advance: .next),
        LessonStep(PartyBoardStep.items, "Items",
                   "Lunch bags and the pantry give you items. Tap one before you roll to use it.",
                   symbol: "bag.fill", advance: .next),
        LessonStep(PartyBoardStep.forks, "Forks",
                   "Where the path splits, tap the sign for the way you want. It says how far the golden spoon is.",
                   symbol: "arrow.triangle.branch", advance: .next),
        LessonStep(PartyBoardStep.win, "Win",
                   "After the last round you race up a cake for one more spoon. Then the most golden spoons wins.",
                   symbol: "trophy.fill", advance: .next),
    ]
}
