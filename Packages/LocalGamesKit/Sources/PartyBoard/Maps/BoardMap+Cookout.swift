import Foundation

extension BoardMap {
    /// A picnic table in the yard, with the grill at the back of it. The loop runs the other way round from the counter's:
    /// along the front, up the left, past the grill and down the right. The way over the grill is the short one with the
    /// good spaces, but its lid shuts for two rounds in every four. A tray of hot dogs cuts the grill off altogether, and a
    /// spatula flips you up on the cooler, where the Raccoon lives; a beach towel is the slide back down. The trick is the
    /// coals: they flare and throw everyone on the grill to the far end of the table.
    public static let cookout: BoardMap = {
        var b = Builder()
        let loop = b.line([
            (.start, [26, 0.2, 53]), (.crumbs, [15, 0.2, 56]), (.crumbs, [4, 0.2, 53]), (.bag, [-7, 0.2, 56]),
            (.spill, [-18, 0.2, 53]), (.crumbs, [-29, 0.2, 48]), (.fortune, [-34, 0, 36]), (.crumbs, [-32, 0, 24]),
            (.duel, [-34, 0, 12]), (.crumbs, [-32, 0, 0]), (.trick, [-34, 0, -12]), (.crumbs, [-33, 0, -24]),
            // Round the front of the grill, dipping back toward the table's middle.
            (.spill, [-22, 0, -15]), (.crumbs, [-17, 0, -4]), (.bag, [-6, 0, 2]), (.fortune, [6, 0, 2]), (.crumbs, [17, 0, -4]),
            (.trick, [22, 0, -15]),
            // Down the right.
            (.crumbs, [33, 0, -22]), (.bag, [35, 0, -10]), (.duel, [33, 0, 2]), (.crumbs, [35, 0, 14]), (.crumbs, [33, 0, 26]),
            (.spill, [34, 0, 38]),
        ], loops: true)
        let grill = b.line([(.bag, [-18, grate, -40]), (.crumbs, [-6, grate, -44]), (.bag, [6, grate, -40]), (.crumbs, [18, grate, -44])],
                           risky: true)
        b.join(loop[11], to: grill[0])
        b.join(grill[3], to: loop[18])
        let tray = b.line([(.crumbs, [-19, 1.6, 25]), (.fortune, [-7, 1.6, 27]), (.crumbs, [5, 1.6, 25]), (.bag, [17, 1.6, 27])])
        b.join(loop[7], to: tray[0])
        b.join(tray[3], to: loop[22])
        let cooler = b.line([(.bag, [37, coolerTop, -49]), (.crumbs, [43, coolerTop, -61]), (.fortune, [55, coolerTop, -65]), (.crumbs, [50, coolerTop, -48])])
        b.join(loop[18], to: cooler[0], .launch)
        b.join(cooler[3], to: loop[19], .slide)
        return BoardMap(
            id: "cookout", name: "The Cookout", spaces: b.spaces,
            spoonStops: [Stop(space: loop[19], position: [47, 0, -4]), Stop(space: loop[2], position: [4, 0, 65]),
                         Stop(space: loop[9], position: [-43, 0, 0]), Stop(space: cooler[2], position: [60, coolerTop, -72]),
                         Stop(space: loop[15], position: [6, 0, 11])],
            shops: [Stop(space: loop[6], position: [-46, 0, 38], yaw: 0.6)],
            thieves: [Stop(space: cooler[1], position: [34, coolerTop, -64], yaw: 0.45)],
            trick: .fling(to: loop[3]),
            gate: Gate(every: 2, out: loop[18], shuts: "The grill lid comes down", opens: "The grill lid is up", closed: "No way over the grill for 2 rounds",
                       open: "The way over the grill is open for 2 rounds", letOut: "Everyone on the grill got out in time"),
            words: Words(shop: "the lemonade stand", thief: "Raccoon", trickSet: "The coals start to glow", trickAlready: "The coals are already glowing",
                         trickWarning: "They flare after the next turn. Get off the grill", trickNow: "They flare right after this turn", trick: "The coals flared up",
                         caught: "Everyone on the grill was thrown to the front", missed: "Nobody was on the grill", trickSoon: "The coals flare next turn",
                         trickSymbol: "flame.fill"),
            signs: [grill[0]: Sign(title: "Over the grill", symbol: "flame.fill"), loop[12]: Sign(title: "Round the grill", symbol: "arrow.triangle.turn.up.right.diamond.fill"),
                    tray[0]: Sign(title: "Hot dog tray", symbol: "arrow.right"), loop[8]: Sign(title: "Along the table", symbol: "arrow.up"),
                    cooler[0]: Sign(title: "Spatula flip", symbol: "arrow.up.to.line"), loop[19]: Sign(title: "Past the cooler", symbol: "arrow.down")],
            centre: [3, 0, -4], half: [50, 68])
    }()

    /// How high the cookout's grate and cooler stand.
    static let grate: Double = 6.5, coolerTop: Double = 24
}
