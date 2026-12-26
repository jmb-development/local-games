import Foundation

extension BoardMap {
    /// The kitchen counter round the sink. A loop of 23 spaces, a wooden spoon laid across the sink as a short cut
    /// that skips the back corner, a chopping board that cuts the whole back off, and a shelf the toaster throws you up
    /// to, where the Mouse lives; a tea towel is the slide back down. The trick is the tap: it floods the sink and
    /// washes the spoon clean.
    public static let counter: BoardMap = {
        var b = Builder()
        // The loop, from the napkin along the front, up the right, behind the sink and down the left.
        let loop = b.line([
            (.start, [-27, 0.2, 52]), (.crumbs, [-16, 0.2, 55]), (.bag, [-5, 0.2, 52]), (.crumbs, [6, 0.2, 55]),
            (.spill, [17, 0.2, 52]), (.crumbs, [28, 0.2, 46]), (.fortune, [32, 0, 34]), (.crumbs, [31, 0, 21]),
            (.duel, [32, 0, 8]), (.trick, [31, 0, -5]), (.crumbs, [32, 0, -18]), (.bag, [29, 0, -31]),
            (.crumbs, [19, 0, -38]), (.spill, [9, 0, -41]), (.crumbs, [-3, 0, -41]), (.fortune, [-14, 0, -39]),
            (.crumbs, [-25, 0, -34]), (.trick, [-31, 0, -22]), (.crumbs, [-32, 0, -9]), (.bag, [-31, 0, 4]),
            (.spill, [-32, 0, 17]), (.crumbs, [-31, 0, 29]), (.duel, [-31, 0.2, 41]),
        ], loops: true)
        let bridge = b.line([(.bag, [15, 2.2, -6.5]), (.crumbs, [0, 2.2, -7.5]), (.trick, [-15, 2.2, -8.5])], risky: true)
        b.join(loop[9], to: bridge[0])
        b.join(bridge[2], to: loop[18])
        let board = b.line([(.crumbs, [18, 2.4, 26]), (.fortune, [6, 2.4, 27]), (.crumbs, [-6, 2.4, 26]), (.bag, [-18, 2.4, 27])])
        b.join(loop[6], to: board[0])
        b.join(board[3], to: loop[21])
        let shelf = b.line([(.bag, [28, shelfTop, -67]), (.crumbs, [15, shelfTop, -67]), (.fortune, [2, shelfTop, -67]),
                            (.crumbs, [-11, shelfTop, -67]), (.crumbs, [-24, shelfTop, -67])])
        b.join(loop[11], to: shelf[0], .launch)
        b.join(shelf[4], to: loop[16], .slide)
        return BoardMap(
            id: "counter", name: "The Counter", spaces: b.spaces,
            spoonStops: [Stop(space: loop[16], position: [-41, 0, -34]), Stop(space: loop[3], position: [6, 0, 65]),
                         Stop(space: loop[8], position: [42, 0, 9]), Stop(space: shelf[2], position: [2, shelfTop, -73]),
                         Stop(space: loop[20], position: [-42, 0, 19])],
            shops: [Stop(space: loop[6], position: [50, 0, 38], yaw: -0.6)],
            thieves: [Stop(space: shelf[4], position: [-35, shelfTop, -66], yaw: 0.65)],
            trick: .wash(to: loop[9]),
            words: Words(shop: "the pantry", thief: "Mouse", trickSet: "The tap starts to gurgle", trickAlready: "The tap is already gurgling",
                         trickWarning: "It floods after the next turn. Get off the bridge", trickNow: "It floods right after this turn", trick: "The sink flooded",
                         caught: "Everyone on the bridge was washed back", missed: "Nobody was on the bridge", trickSoon: "The sink floods next turn", trickSymbol: "drop.fill"),
            signs: [bridge[0]: Sign(title: "Spoon bridge", symbol: "drop.fill"), loop[10]: Sign(title: "Round the sink", symbol: "arrow.triangle.turn.up.right.diamond.fill"),
                    board[0]: Sign(title: "Chopping board", symbol: "rectangle.fill"), loop[7]: Sign(title: "Along the sink", symbol: "arrow.up"),
                    shelf[0]: Sign(title: "Toaster lift", symbol: "arrow.up.to.line"), loop[12]: Sign(title: "Behind the sink", symbol: "arrow.left")],
            centre: [0, 0, -8], half: [46, 72])
    }()

    /// How high the counter map's shelf stands.
    static let shelfTop: Double = 31
}
