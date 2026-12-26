import Foundation

extension BoardMap {
    /// A kitchen garden. The golden spoon hides under one of seven upturned flowerpots, so the way to it is a search: walk
    /// past a pot and you lift it, and everybody sees what was there. Stepping stones loop round the vegetable beds; a
    /// plank through the carrots is the short way across and a path through the lettuces the long one, and a mushroom
    /// bounces you up on the tree stump, where the Magpie lives; a gutter is the slide back down. The trick is the hose: it
    /// shakes, then sweeps the plank clean.
    public static let garden: BoardMap = {
        var b = Builder()
        let loop = b.line([
            (.start, [0, 0, 55]), (.crumbs, [13, 0, 53]), (.bag, [24, 0, 48]), (.crumbs, [33, 0, 39]), (.spill, [35, 0, 27]),
            (.fortune, [32, 0, 15]), (.crumbs, [35, 0, 3]), (.duel, [33, 0, -9]), (.trick, [35, 0, -21]), (.crumbs, [31, 0, -33]),
            (.bag, [21, 0, -42]), (.crumbs, [10, 0, -48]), (.spill, [-2, 0, -46]), (.crumbs, [-9, 0, -37]), (.fortune, [-13, 0, -27]),
            (.crumbs, [-24, 0, -22]), (.trick, [-35, 0, -13]), (.crumbs, [-33, 0, -1]), (.bag, [-35, 0, 11]), (.duel, [-33, 0, 23]),
            (.crumbs, [-35, 0, 35]), (.spill, [-27, 0, 45]), (.crumbs, [-14, 0, 52]),
        ], loops: true)
        let plank = b.line([(.crumbs, [19, 1.4, 17]), (.bag, [6, 1.4, 19]), (.crumbs, [-7, 1.4, 17]), (.fortune, [-20, 1.4, 19])], risky: true)
        b.join(loop[5], to: plank[0])
        b.join(plank[3], to: loop[19])
        let lettuces = b.line([(.crumbs, [-3, 0, -18]), (.bag, [6, 0, -9]), (.crumbs, [6, 0, 4])])
        b.join(loop[14], to: lettuces[0])
        b.join(lettuces[2], to: plank[1])
        let stump = b.line([(.bag, [-23, stumpTop, -47]), (.crumbs, [-25, stumpTop, -61]), (.crumbs, [-40, stumpTop, -62]), (.crumbs, [-43, stumpTop, -46])])
        b.join(loop[11], to: stump[0], .launch)
        b.join(stump[3], to: loop[16], .slide)
        return BoardMap(
            id: "garden", name: "The Garden", spaces: b.spaces,
            spoonStops: [Stop(space: loop[3], position: [43, 0, 43]), Stop(space: loop[7], position: [44, 0, -9]), Stop(space: loop[10], position: [25, 0, -53]),
                         Stop(space: loop[17], position: [-44, 0, 0]), Stop(space: loop[22], position: [-14, 0, 63]), Stop(space: plank[2], position: [-7, 0, 30]),
                         Stop(space: lettuces[1], position: [17, 0, -9])],
            hidesSpoons: true,
            shops: [Stop(space: loop[20], position: [-47, 0, 38], yaw: 0.5)],
            thieves: [Stop(space: stump[2], position: [-33, stumpTop, -54], yaw: 0.2)],
            trick: .sweep(to: loop[5]),
            words: Words(shop: "the farm stand", thief: "Magpie", trickSet: "The hose starts to shake", trickAlready: "The hose is already shaking",
                         trickWarning: "It goes off after the next turn. Get off the plank", trickNow: "It goes off right after this turn", trick: "The hose went off",
                         caught: "Everyone on the plank was swept back", missed: "Nobody was on the plank", trickSoon: "The hose goes off next turn",
                         trickSymbol: "drop.fill"),
            signs: [plank[0]: Sign(title: "Carrot plank", symbol: "arrow.left"), loop[6]: Sign(title: "Along the bed", symbol: "arrow.up"),
                    lettuces[0]: Sign(title: "Lettuce path", symbol: "leaf.fill"), loop[15]: Sign(title: "Round the stump", symbol: "arrow.left"),
                    stump[0]: Sign(title: "Mushroom bounce", symbol: "arrow.up.to.line"), loop[12]: Sign(title: "Under the fence", symbol: "arrow.turn.up.left")],
            centre: [0, 0, -4], half: [47, 68])
    }()

    /// How high the garden's tree stump stands.
    static let stumpTop: Double = 19
}
