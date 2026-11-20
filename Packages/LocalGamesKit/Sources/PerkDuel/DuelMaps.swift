import Foundation
import RealtimeKit

// The maps, as data. Each is a cross-section of part of a kitchen. Coordinates are world units; y grows down.

public enum DuelMaps {
    /// The maps in the rotation. Every one carries `TerrainCoverage.minimum` of every class (checked by
    /// `PerkDuelMapTests`), so a perk picked on one map still works on the next.
    public static let all: [MapDef] = [tableEdge, shelfStack, dishRack, hob]

    /// The map for `id`; `wide` gives its wider cut for three or four players (`widened`).
    public static func def(_ id: MapID, wide: Bool = false) -> MapDef {
        if wide { return wideDefs[id] ?? def(id) }
        switch id {
        case .tableEdge: return tableEdge
        case .shelfStack: return shelfStack
        case .dishRack: return dishRack
        case .hob: return hob
        case .practice: return practice
        }
    }

    // MARK: Wider cuts for three or four players

    /// Where each map is widened for three or four players, and the start spots there. A seam at `x` adds `add`
    /// units at that x: everything right of it moves right, and a slab or span that crosses it gets longer, so the
    /// seams sit where every surface at that x is solid (or there is none), and no gap anyone jumps gets wider.
    /// Heights never change. Seats 0 and 1 keep the two-player spots' layout; seats 2 and 3 are spread out.
    struct Widening {
        var seams: [(x: Double, add: Double)]
        var spawns: [Vec2]
    }

    static let widenings: [MapID: Widening] = [
        // Seams in the open table between the butter and the salt, and between the jar and the spoon (the wall
        // shelf above gets longer). 760 -> 980. Seat 3 starts on the chair rail off the left end.
        .tableEdge: Widening(seams: [(178, 110), (502, 110)],
                             spawns: [Vec2(300, 330), Vec2(580, 282), Vec2(856, 330), Vec2(56, 292)]),
        // Seams where the floor and the side shelves are solid at every level (nothing crosses the middle gap
        // differently). 640 -> 760.
        .shelfStack: Widening(seams: [(100, 60), (500, 60)],
                              spawns: [Vec2(170, 440), Vec2(480, 316), Vec2(650, 440), Vec2(330, 192)]),
        // Seams in the open draining board: left of the tray and between the rack and the colander (the rack's
        // slats keep their gaps). 780 -> 920.
        .dishRack: Widening(seams: [(300, 80), (735, 60)],
                            spawns: [Vec2(500, 360), Vec2(712, 300), Vec2(830, 360), Vec2(105, 250)]),
        // Seams in the cooker top past the pan's handle and past the tomato; the rail and the hood's lip above
        // get longer, the rings, steam and shelves keep their size. 800 -> 960.
        .hob: Widening(seams: [(318, 60), (470, 100)],
                       spawns: [Vec2(170, 238), Vec2(772, 226), Vec2(420, 222), Vec2(540, 350)]),
    ]

    private static let wideDefs: [MapID: MapDef] = {
        var out: [MapID: MapDef] = [:]
        for (id, w) in widenings { out[id] = widened(def(id), seams: w.seams, spawns: w.spawns) }
        return out
    }()

    /// `def` with width added at each seam (see `Widening`).
    static func widened(_ def: MapDef, seams: [(x: Double, add: Double)], spawns: [Vec2]) -> MapDef {
        func shift(_ x: Double) -> Double { x + seams.reduce(0) { $1.x < x ? $0 + $1.add : $0 } }
        var out = def
        out.wide = true
        out.size.x += seams.reduce(0) { $0 + $1.add }
        out.pieces = def.pieces.map { p in
            var q = p
            q.x = shift(p.x)
            if p.kind.spec.isSpan { q.x1 = shift(p.x1) }
            return q
        }
        out.spawns = spawns
        return out
    }

    /// A. One long surface with a drop at both ends: knockback and edges, a plate to hop, a spoon to catapult from.
    public static let tableEdge = MapDef(
        id: .tableEdge, name: "Table edge", size: Vec2(760, 430),
        // Seats 0 and 1 start on the table and on the jar, 280 u apart and 48 u apart in height: the first view is
        // at full zoom with the table near the bottom of the screen. (Both on the table at opposite ends put each in
        // a thumb corner, and the camera lifted the table to 220 of 375 pt to clear them.)
        spawns: [Vec2(190, 330), Vec2(470, 282), Vec2(636, 330), Vec2(490, 214)],
        pieces: [
            .slab(110, 330, 650, 430),               // the table, seen end on; open air beyond both ends
            .span(.shelf, 24, 88, 292),              // top rail of a chair, off the left end
            .put(.butter, 140, on: 330),             // 117...163, by the left edge
            .put(.saltShaker, 225, on: 330),         // 216...234, top 294
            .put(.plateOnCup, 290, on: 330),         // plate 250...330 at y 304
            .put(.mug, 380, on: 330),                // 362...398, top 290
            .span(.cracker, 398, 454, 290),          // bridge from mug to jar
            .put(.jar, 470, on: 330),                // 454...486, top 282
            .put(.spoonSeesaw, 570, on: 330),        // 518...622 at y 318
            .span(.spatula, 650, 706, 330),          // diving board over the right end
            .span(.shelf, 420, 560, 214),            // wall shelf
            .put(.tin, 535, on: 214),                // 520...550, top 176
            .put(.apple, 450, on: 214),              // on the shelf; rolls off when hit
        ])

    /// B. A pantry, taller than it is wide: small shelves 62 u apart, a cupboard wall on the left, an open right side
    /// and a gap in the floor bridged by a knife and a cracker. Short sight lines, lots of bounces, drops through
    /// the shelves to escape.
    public static let shelfStack = MapDef(
        id: .shelfStack, name: "Pantry shelves", size: Vec2(640, 480),
        // Seat 1 starts on the right end of level 2 rather than the floor's right end, for the same reason as on the
        // table: the first view then has the floor near the bottom of the screen.
        spawns: [Vec2(110, 440), Vec2(420, 316), Vec2(530, 440), Vec2(270, 192)],
        pieces: [
            .slab(-30, 40, 0, 480),                  // cupboard side: a wall to bounce peas off and cling to
            .slab(0, 440, 226, 480), .slab(410, 440, 640, 480),     // floor, with a gap 226...410
            .span(.knife, 226, 330, 440), .span(.cracker, 330, 410, 440),   // the bridge; the cracker half breaks
            .span(.shelf, 0, 190, 378), .span(.shelf, 450, 620, 378),       // level 1
            .span(.shelf, 200, 440, 316),                                   // level 2
            .span(.shelf, 0, 230, 254), .span(.shelf, 410, 600, 254),       // level 3
            .span(.shelf, 240, 400, 192),                                   // level 4
            .span(.shelf, 60, 230, 130), .span(.shelf, 410, 540, 130),      // top
            .put(.sponge, 60, on: 440),              // 32...88: launches to level 1 and above
            .put(.forkLadder, 432, on: 440),         // rungs 418...446 at y 414, 388, 362, 336
            .put(.tin, 40, on: 378),                 // 25...55, top 340
            .put(.sugarCubes, 520, on: 378),         // 506...534, top 350
            .put(.plateOnCup, 320, on: 316),         // plate 280...360 at y 290
            .put(.tomato, 120, on: 254),
            .put(.jar, 560, on: 254),                // 544...576, top 206
            .put(.butter, 320, on: 192),             // 297...343, top 178
            .put(.ladle, 320, on: 100),              // hangs between the top shelves (centre 320, 100)
        ])

    /// C. A dish rack beside the sink: slats to drop through, thin plate walls, and a sink to fall into. Three
    /// layers within 120 u of each other; the left third is a hole with one perch (the tap) over it.
    public static let dishRack = MapDef(
        id: .dishRack, name: "Dish rack", size: Vec2(780, 440),
        // Seat 1 starts on a rack slat, seat 2 on the board's right end (swapped, for the first view).
        spawns: [Vec2(420, 360), Vec2(632, 300), Vec2(690, 360), Vec2(105, 250)],
        pieces: [
            .slab(0, 330, 40, 440),                  // far rim of the sink
            .slab(210, 360, 780, 440),               // draining board; the sink is the gap 40...210
            .span(.tap, 60, 150, 250),               // spout over the sink
            .put(.sponge, 240, on: 360),             // 212...268, on the sink's edge: launches over the water
            .put(.soap, 290, on: 360),               // slides into the sink when shoved
            .put(.plateOnCup, 350, on: 360),         // a tray on a glass: 310...390 at y 334
            .span(.rackSlat, 400, 444, 300), .span(.rackSlat, 470, 514, 300), .span(.rackSlat, 540, 584, 300),
            .span(.rackSlat, 610, 654, 300), .span(.rackSlat, 680, 724, 300),      // 26 u gaps; 60 u crawl space below
            .put(.uprightPlate, 492, on: 300), .put(.uprightPlate, 562, on: 300),  // thin walls, top y 248
            .span(.cracker, 492, 562, 248),          // lying across the two plates
            .span(.shelf, 600, 724, 236),            // cup shelf
            .put(.colander, 748, on: 360),           // steel dome at the right end
        ])

    /// D. The cooker top and the wall above it: the hazard map. Two rings take turns to be hot, steam lifts, nearly
    /// everything is steel. Four levels, each a jump or a jump and the air jump (72 u and 125 u) above the last:
    /// the cooker top at 350 with the pan, toast, pot and kettle on it (310 to 332); a spice shelf on the left
    /// (238), the utensil rail in the middle (222) and a lid shelf over the kettle (226); and the extractor hood's
    /// lip across the middle (172), reached from the rail, the tallest spice jar or the lid shelf. The lip was at
    /// 146 and sat behind the score capsule: from it to the cooker top (and 10 u of counter edge) is now 192 u,
    /// which fits under the HUD band at the closest zoom on every phone (`DuelCamera.ledgeMargin`).
    public static let hob = MapDef(
        id: .hob, name: "Hob", size: Vec2(800, 440),
        // A two-player round starts on the spice shelf and the lid shelf, so the first view is the whole wall
        // (both on the cooker top at opposite ends put each in a thumb corner, and the camera had to lift the
        // cooker top two thirds of the way up the screen to clear them).
        spawns: [Vec2(170, 238), Vec2(612, 226), Vec2(360, 222), Vec2(282, 326)],
        pieces: [
            .slab(60, 350, 740, 440),                // the cooker top; open at both ends
            .span(.spatula, 4, 60, 350),             // diving board over the left end
            .span(.hobRing, 150, 250, 350, phase: 0),
            .put(.pan, 200, on: 350),                // 150...250, top 332; hot when the ring is
            .span(.panHandle, 250, 314, 326),
            .put(.butter, 345, on: 350),             // 322...368, top 336
            .put(.toast, 410, on: 350),              // 390...430, top 310
            .put(.tomato, 455, on: 350),
            // Spec 6.5 has 515...615, which the pot covers but for its edges, so nobody could ever stand on it
            // hot. Moved out 16 u each end: the strips of cooker top beside the pot are hot in turn with the pan.
            .span(.hobRing, 499, 631, 350, phase: 6),
            .put(.pot, 565, on: 350),                // 525...605, top 294
            .put(.potLid, 565, on: 294),             // 519...611 at y 288
            .put(.steamVent, 565, on: 288, phase: 2),        // the pot boils on its own 6 s cycle: a lift to the hood
            .put(.kettle, 672, on: 350),             // 640...704, top 296
            .put(.steamVent, 718, on: 330, phase: 3),        // the spout, guarding the right end
            .span(.shelf, 300, 500, 222),            // utensil rail
            .put(.ladle, 400, on: 252),              // hangs under the rail
            .span(.shelf, 80, 220, 238),             // spice shelf: 112 u over the cooker top, 94 over the pan
            .put(.saltShaker, 200, on: 238),         // the tall spice jar, 191...209, top 202: a step to the hood
            .span(.shelf, 586, 700, 226),            // lid shelf over the kettle (70 u up from its lid); clear of
                                                     // both steam columns (551...579 and 704...732)
            .span(.shelf, 270, 530, 172),            // the extractor hood's lip: 50 u over the rail (its lamps
                                                     // end 11 u over a head on the rail)
        ])

    /// A test floor: 440 u of bare flat floor on the left for exact numbers, then one piece of each class. A wall
    /// closes the left side; the right end of the floor is an open drop.
    public static let practice = MapDef(
        id: .practice, name: "Practice", size: Vec2(900, 400),
        spawns: [Vec2(100, 340), Vec2(300, 340), Vec2(200, 340), Vec2(380, 340)],
        pieces: [
            .slab(0, 340, 900, 400),                 // the floor
            .slab(-30, 140, 0, 400),                 // a wall on the left
            .span(.shelf, 460, 560, 280),            // ledge
            .put(.apple, 510, on: 280),              // loose, on the shelf
            .put(.tin, 600, on: 340),                // steel, 585...615, top 302
            .put(.butter, 660, on: 340),             // slippery, 637...683, top 326
            .put(.sponge, 730, on: 340),             // springy, 702...758, top 322
            .put(.sugarCubes, 790, on: 340),         // crumbly, 776...804, top 312
            .put(.plateOnCup, 850, on: 340),         // tippable, plate 810...890 at y 314
        ])
}
