import Foundation
import RealtimeKit

/// The Cookout Cup: a backyard cookout told in four races, in order: Patio Picnic (the picnic table set out),
/// Grill's On (the grate, flare-ups and a spatula flipping burgers), Garden Games (the herb beds, a sprinkler and
/// the kids' ball) and Dessert (watermelon, melting ice cream and marshmallows by the fire pit). Each takes a
/// Tidy-Up Cup slot (`RaceScenes.slots`) as it is finished.
///
/// The karts are tiny: a 140-wide road is about the width of a dinner plate, so the picnic table is a cliff, the
/// cooler a hill and a ketchup bottle a tower. Giant people only ever show as a hand or a utensil reaching in.
public enum CookoutCup {
    /// The finished scenes, in story order.
    public static let scenes: [RaceScene] = [patioPicnic, grillsOn, gardenGames, dessert]

    /// What the 3D view draws for each of the cup's hazards and platforms (`RaceScene.Hazard.look`,
    /// `RaceScene.Platform.look`), read by `CookoutCupArt`.
    public enum Look {
        /// A ketchup bottle squeezed from above: a red puddle that holds you up.
        public static let ketchup = 1
        /// The same in mustard yellow.
        public static let mustard = 2
        /// A column of ants marching across the road with crumbs: run into it and you spin.
        public static let ants = 3
        /// A flare-up: flames lick up through the grate (it glows first). Run into it and you spin.
        public static let flare = 10
        /// A giant spatula flipping a burger: it slides under first (a scrape and its shadow), then flips the
        /// burger and sweeps across, shoving you toward the grill's open front.
        public static let spatula = 11
        /// A barbecue-sauce bottle squeezed from above: a sticky brown puddle.
        public static let sauce = 12
        /// An oscillating lawn sprinkler sweeping its spray across the road: the water shoves you to the right.
        public static let sprinkler = 20
        /// The kids' big beach ball rolling across the road from the right (its shadow first): it knocks you left.
        public static let ball = 21
        /// A marshmallow on a long stick, held from outside the bend and swung down across the road to the fire (its
        /// shadow first, and the marshmallow glowing): it knocks you toward the fire's stones.
        public static let marshmallow = 30
        /// A chocolate sauce bottle squeezed from above: a sticky brown puddle that holds you up.
        public static let chocolate = 31
    }

    /// The backyard's colours: wooden decking, red-and-white picnic check, lawn and a summer sky.
    public static let theme = RaceTheme(
        road: RaceRGB(0.62, 0.45, 0.3), kerb: RaceRGB(0.86, 0.22, 0.2), ground: RaceRGB(0.42, 0.66, 0.33),
        groundAlt: RaceRGB(0.38, 0.61, 0.3), barrier: RaceRGB(0.86, 0.22, 0.2), prop: RaceRGB(0.2, 0.5, 0.22),
        propAlt: RaceRGB(0.5, 0.33, 0.2), sky: RaceRGB(0.58, 0.8, 0.97), pattern: .checks, props: .trees)

    // MARK: 1. Patio Picnic

    /// The picnic table set out on the patio, the grill not lit yet.
    ///
    /// The start is on the tablecloth, along the table's edge (plates and cups on the left, a drop to the decking
    /// on the right), over a few rucks in the cloth and through a chicane between the ketchup and the mustard,
    /// which get squeezed in turn. Round the end of the table you slide down the cloth where it hangs off, onto
    /// the decking, where ants march across with crumbs. Up the cooler's open lid, off its edge in a jump onto
    /// the bench, along the bench (no sides), round the picnic basket's lid and up a leaning chopping board back
    /// onto the table. On lap 2 or 3 a hand knocks a cup of lemonade over at the end of the table, and the cloth
    /// there turns sticky for the rest of the race.
    static let patioPicnic: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1000, -420), Vec2(-180, -420), Vec2(0, -280), Vec2(200, -280), Vec2(380, -420), Vec2(1000, -420),
             Vec2(1000, 440), Vec2(-1000, 440)],
            radii: [260, 200, 200, 200, 200, 260, 260, 260], start: 0.6)
        // Lap fractions of the parts of the lap (about 5,350 long: 0.01 is about 53).
        let table = 95.0, bench = 45.0, lid = 60.0
        return RaceScene(
            cup: .cookout, order: 0, name: "Patio Picnic", symbol: "sun.max.fill", theme: theme, track: track,
            art: PatioPicnic.art,
            pieces: [
                // The cooler lid's edge: three ramps across the road, lips at the gap.
                RaceScene.Piece(.ramp, at: PatioPicnic.ramp, lateral: -46),
                RaceScene.Piece(.ramp, at: PatioPicnic.ramp, lateral: 0),
                RaceScene.Piece(.ramp, at: PatioPicnic.ramp, lateral: 46),
            ],
            levels: [
                // Rucks in the tablecloth after the start.
                RaceScene.Level(at: 0.000, height: table),
                RaceScene.Level(at: 0.018, height: table + 14),
                RaceScene.Level(at: 0.034, height: table),
                // Along the table and round its end.
                RaceScene.Level(at: 0.300, height: table),
                // Down the cloth hanging off the end, onto the decking.
                RaceScene.Level(at: 0.360, height: 0),
                RaceScene.Level(at: 0.500, height: 0),
                // Up the cooler's open lid, flat at its edge, the bench across the gap.
                RaceScene.Level(at: 0.552, height: lid),
                RaceScene.Level(at: PatioPicnic.gap.from, height: lid),
                RaceScene.Level(at: PatioPicnic.gap.to, height: bench),
                // Along the bench and round the basket's lid, then up the chopping board.
                RaceScene.Level(at: 0.822, height: bench),
                RaceScene.Level(at: 0.876, height: table),
                // A ruck on the way back to the start.
                RaceScene.Level(at: 0.960, height: table),
                RaceScene.Level(at: 0.978, height: table + 12),
            ],
            sections: [
                // The tablecloth along the table's edge: plates on the left, the drop to the decking on the right.
                RaceScene.Section(from: 0.957, to: 0.245, surface: .cloth, left: .wall, right: .open),
                // After the lemonade goes over, the end of the table is sticky.
                RaceScene.Section(from: PatioPicnic.spill.from, to: PatioPicnic.spill.to, surface: .cloth, left: .wall,
                                  right: .open, after: (event: PatioPicnic.lemonade, surface: PatioPicnic.sticky)),
                // Round the end of the table (a jug and the napkins hem it in).
                RaceScene.Section(from: 0.245, to: 0.300, surface: .cloth),
                // The cloth hanging off the end of the table, down to the decking: no sides.
                .ledge(from: 0.300, to: 0.360, surface: .cloth),
                // The decking, between the planters.
                RaceScene.Section(from: 0.360, to: 0.500, surface: .wood),
                // Up the cooler's open lid: no sides.
                .ledge(from: 0.500, to: PatioPicnic.gap.from, surface: .plastic),
                // The jump down onto the bench (the decking far below).
                .gap(from: PatioPicnic.gap.from, to: PatioPicnic.gap.to, surface: .wood),
                // The bench: a long plank with no sides.
                .ledge(from: PatioPicnic.gap.to, to: 0.735, surface: .board),
                // Round the picnic basket's lid, between its handles.
                RaceScene.Section(from: 0.735, to: 0.822, surface: .wood),
                // Up the chopping board leant against the table, and round onto the cloth.
                RaceScene.Section(from: 0.822, to: 0.876, surface: .board),
                RaceScene.Section(from: 0.876, to: 0.957, surface: .cloth),
            ],
            hazards: [
                // The chicane: ketchup squeezed onto one apex, mustard onto the other, turn and turn about.
                RaceScene.Hazard(at: 0.103, lateral: 22, halfLength: 48, halfWidth: 40, period: 150, offset: 0,
                                 warn: 36, active: 45, effect: .slow, look: Look.ketchup),
                RaceScene.Hazard(at: 0.139, lateral: -22, halfLength: 48, halfWidth: 40, period: 150, offset: 75,
                                 warn: 36, active: 45, effect: .slow, look: Look.mustard),
                // Ants across the decking, from the left and then from the right.
                RaceScene.Hazard(at: 0.378, lateral: -30, halfLength: 12, halfWidth: 42, round: false, period: 135,
                                 offset: 0, warn: 40, active: 30, effect: .spin, look: Look.ants),
                RaceScene.Hazard(at: 0.432, lateral: 30, halfLength: 12, halfWidth: 42, round: false, period: 135,
                                 offset: 60, warn: 40, active: 30, effect: .spin, look: Look.ants),
                // And across the bench.
                RaceScene.Hazard(at: 0.660, lateral: 0, halfLength: 12, halfWidth: 34, round: false, period: 165,
                                 offset: 30, warn: 40, active: 30, effect: .spin, look: Look.ants),
            ],
            events: [
                // The lemonade goes over on lap 2 or 3.
                RaceScene.Event(laps: 2...3, warn: 90),
            ])
    }()

    /// Where Patio Picnic's parts are, for its art.
    enum PatioPicnic {
        static let art = "cookout.patio"
        /// The middle of the ramps at the cooler lid's edge (their lips, 26 further on, are where the gap starts).
        static let ramp = 0.5561
        /// The jump from the cooler lid to the bench.
        static let gap = (from: 0.5610, to: 0.5710)
        /// The stretch the lemonade spills over, and the event that spills it.
        static let spill = (from: 0.198, to: 0.243)
        static let lemonade = 0
        /// Lemonade-soaked cloth: it drags.
        static let sticky = RaceScene.Surface(.cloth, speed: 0.72)
        /// Where the cup stands (beside the spill, on the table) and the bottles of the chicane (both on the table,
        /// on the inside of the jink: the road bends out round them).
        static let cup = 0.215
        static let ketchupBottle = (at: 0.103, lateral: -185.0)
        static let mustardBottle = (at: 0.139, lateral: -185.0)
        /// The table's top (the start straight to the end of the table), the cooler and the bench, as lap fractions.
        static let tableTop = (from: 0.876, to: 0.300)
        static let cooler = (from: 0.495, to: 0.561)
        static let benchPlank = (from: 0.571, to: 0.735)
        static let basket = (from: 0.735, to: 0.822)
    }

    // MARK: 2. Grill's On

    /// The gas grill, lit: the race runs on its grate, the coals glowing underneath.
    ///
    /// The start is on the back of the grate, then round its far end with flare-ups licking up through the bars.
    /// Along the front a giant spatula flips burgers and can shove you off the open front edge. At the end of
    /// the grate you drive up a pack of hot dogs and jump down onto the side shelf, where the barbecue sauce gets
    /// squeezed, then back across the middle of the grate past the hot dogs, round a hairpin, up a burger box
    /// onto the warming rack (no sides) and down its bracket to the start. On lap 2 or 3 someone turns the heat
    /// up and the middle of the grate flares too.
    static let grillsOn: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-420, -560), Vec2(700, -560), Vec2(700, 560), Vec2(-850, 560), Vec2(-850, 170), Vec2(322, 170),
             Vec2(322, -160), Vec2(-420, -160)],
            radii: [170, 285, 285, 190, 180, 150, 150, 150], start: 0.5)
        // Lap fractions (about 6,150 long: 0.01 is about 62).
        let grate = 90.0, shelf = 80.0, packet = 112.0, rack = 150.0
        typealias G = GrillsOn
        var theme = CookoutCup.theme
        theme.kerb = RaceRGB(0.95, 0.55, 0.15)
        theme.barrier = RaceRGB(0.2, 0.2, 0.2)
        return RaceScene(
            cup: .cookout, order: 1, name: "Grill's On", symbol: "flame.fill", theme: theme, track: track,
            art: G.art,
            pieces: [
                // The hot dog pack's end: three ramps across the road, lips at the gap.
                RaceScene.Piece(.ramp, at: G.ramp, lateral: -46),
                RaceScene.Piece(.ramp, at: G.ramp, lateral: 0),
                RaceScene.Piece(.ramp, at: G.ramp, lateral: 46),
            ],
            levels: [
                RaceScene.Level(at: 0.000, height: grate),
                // Up the hot dog pack at the end of the grate, flat on top, the side shelf below across the gap.
                RaceScene.Level(at: G.front.to, height: grate),
                RaceScene.Level(at: 0.3934, height: packet),
                RaceScene.Level(at: G.gap.from, height: packet),
                RaceScene.Level(at: G.gap.to, height: shelf),
                // Along the shelf, then back up onto the grate.
                RaceScene.Level(at: 0.5577, height: shelf),
                RaceScene.Level(at: 0.5807, height: grate),
                // Up the burger box onto the warming rack, along it and down its bracket.
                RaceScene.Level(at: G.rack.from - 0.025, height: grate),
                RaceScene.Level(at: G.rack.from, height: rack),
                RaceScene.Level(at: G.rack.to, height: rack),
                RaceScene.Level(at: 0.8716, height: grate),
            ],
            sections: [
                // The back of the grate and round its far end.
                RaceScene.Section(from: 0.927, to: G.front.from, surface: .grate),
                // The front of the grate: nothing on the left but a drop to the patio.
                RaceScene.Section(from: G.front.from, to: G.front.to, surface: .grate, left: .open, right: .wall),
                // Up the hot dog pack (no sides) and the jump down onto the side shelf.
                .ledge(from: G.front.to, to: G.gap.from, surface: .plastic),
                .gap(from: G.gap.from, to: G.gap.to, surface: .wood),
                // The side shelf.
                RaceScene.Section(from: G.gap.to, to: 0.6045, surface: .steel),
                // Back across the middle of the grate and round the hairpin.
                RaceScene.Section(from: 0.6045, to: G.rack.from - 0.025, surface: .grate),
                // Up the burger box and along the warming rack: no sides.
                .ledge(from: G.rack.from - 0.025, to: G.rack.from, surface: .paper),
                .ledge(from: G.rack.from, to: G.rack.to, surface: .grate),
                // Down the rack's bracket to the back of the grate.
                RaceScene.Section(from: G.rack.to, to: 0.927, surface: .steel),
            ],
            hazards: [
                // Flare-ups round the far end of the grate, in turn.
                RaceScene.Hazard(at: 0.0266, lateral: 30, halfLength: 32, halfWidth: 32, period: 150, offset: 0,
                                 warn: 40, active: 24, effect: .spin, look: Look.flare),
                RaceScene.Hazard(at: 0.0504, lateral: -30, halfLength: 32, halfWidth: 32, period: 150, offset: 50,
                                 warn: 40, active: 24, effect: .spin, look: Look.flare),
                RaceScene.Hazard(at: 0.136, lateral: 30, halfLength: 32, halfWidth: 32, period: 150, offset: 100,
                                 warn: 40, active: 24, effect: .spin, look: Look.flare),
                RaceScene.Hazard(at: 0.1798, lateral: -30, halfLength: 32, halfWidth: 32, period: 150, offset: 25,
                                 warn: 40, active: 24, effect: .spin, look: Look.flare),
                // The spatula flipping burgers along the front, shoving toward the open edge (on the left).
                RaceScene.Hazard(at: 0.338, lateral: -30, halfLength: 36, halfWidth: 40, period: 165, offset: 0,
                                 warn: 42, active: 22, effect: .knock(-300), look: Look.spatula),
                RaceScene.Hazard(at: 0.368, lateral: 25, halfLength: 36, halfWidth: 40, period: 165, offset: 80,
                                 warn: 42, active: 22, effect: .knock(-300), look: Look.spatula),
                // The barbecue sauce on the shelf.
                RaceScene.Hazard(at: G.sauce, lateral: 25, halfLength: 44, halfWidth: 40, period: 150, offset: 0,
                                 warn: 36, active: 45, effect: .slow, look: Look.sauce),
                // Heat turned up: the middle of the grate flares too.
                RaceScene.Hazard(at: 0.6147, lateral: -35, halfLength: 32, halfWidth: 32, period: 120, offset: 0,
                                 warn: 40, active: 24, effect: .spin, event: G.heat, look: Look.flare),
                RaceScene.Hazard(at: 0.652, lateral: 35, halfLength: 32, halfWidth: 32, period: 120, offset: 40,
                                 warn: 40, active: 24, effect: .spin, event: G.heat, look: Look.flare),
                RaceScene.Hazard(at: 0.678, lateral: -35, halfLength: 32, halfWidth: 32, period: 120, offset: 80,
                                 warn: 40, active: 24, effect: .spin, event: G.heat, look: Look.flare),
            ],
            events: [
                // The heat goes up on lap 2 or 3.
                RaceScene.Event(laps: 2...3, warn: 90),
            ])
    }()

    /// Where Grill's On's parts are, for its art.
    enum GrillsOn {
        static let art = "cookout.grill"
        /// The middle of the ramps at the hot dog pack's end (their lips, 26 further on, are where the gap starts).
        static let ramp = 0.3997
        /// The jump from the hot dog pack down onto the side shelf.
        static let gap = (from: 0.4039, to: 0.4127)
        /// The front of the grate (open on the left), the warming rack, and where the sauce is squeezed.
        static let front = (from: 0.2654, to: 0.3776)
        static let rack = (from: 0.7945, to: 0.8364)
        static let sauce = 0.4744
        /// The sauce bottle stands on the shelf inside the turn.
        static let sauceBottle = (at: 0.4744, lateral: 195.0)
        /// The event that turns the heat up.
        static let heat = 0
        /// The grill's grate (world x, z extents: the far end, back and front edges and the end by the shelf) and
        /// the side shelf's.
        static let grillTop = (minX: -347.0, maxX: 845.0, minZ: -705.0, maxZ: 630.0)
        static let shelfTop = (minX: -1000.0, maxX: -404.0, minZ: 25.0, maxZ: 705.0)
    }

    // MARK: 3. Garden Games

    /// The garden, where the kids were playing: a mown lawn, a raised herb bed, a paddling pool and croquet hoops.
    ///
    /// The start is on the lawn, through the sprinkler sweeping its spray across, round an S between the flower
    /// pots and up a garden trowel onto the herb bed's wooden edge (herbs on the right, a drop to the lawn on the
    /// left). Round the bed's corner and off its end in a jump over the paddling pool, back down onto the lawn,
    /// through the croquet hoops where the kids' beach ball comes rolling across, round another S and along the
    /// hose, where its leak has made a muddy patch. On lap 2 or 3 a hand turns the tap on and the mud spreads.
    static let gardenGames: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1000, -500), Vec2(200, -500), Vec2(200, -100), Vec2(1000, -100), Vec2(1000, 520), Vec2(-200, 520),
             Vec2(-200, 150), Vec2(-1000, 150)],
            radii: [260, 190, 190, 240, 240, 180, 180, 210], start: 0.5)
        // Lap fractions (about 5,310 long: 0.01 is about 53).
        let bed = 55.0
        typealias G = GardenGames
        let theme = RaceTheme(
            road: RaceRGB(0.55, 0.42, 0.3), kerb: RaceRGB(0.85, 0.5, 0.32), ground: RaceRGB(0.4, 0.65, 0.3),
            groundAlt: RaceRGB(0.36, 0.6, 0.27), barrier: RaceRGB(0.5, 0.34, 0.22), prop: RaceRGB(0.25, 0.55, 0.25),
            propAlt: RaceRGB(0.9, 0.75, 0.3), sky: RaceRGB(0.58, 0.8, 0.97), pattern: .stripes, props: .trees)
        return RaceScene(
            cup: .cookout, order: 2, name: "Garden Games", symbol: "camera.macro", theme: theme, track: track,
            art: G.art,
            pieces: [
                // The end of the herb bed: three ramps across the road, lips at the paddling pool.
                RaceScene.Piece(.ramp, at: G.ramp, lateral: -46),
                RaceScene.Piece(.ramp, at: G.ramp, lateral: 0),
                RaceScene.Piece(.ramp, at: G.ramp, lateral: 46),
            ],
            levels: [
                RaceScene.Level(at: 0.000, height: 0),
                // Up the trowel onto the herb bed's edge, along it and round its corner.
                RaceScene.Level(at: G.trowel.from, height: 0),
                RaceScene.Level(at: G.trowel.to, height: bed),
                RaceScene.Level(at: G.pool.from, height: bed),
                // Over the paddling pool, down onto the lawn.
                RaceScene.Level(at: G.pool.to, height: 0),
            ],
            sections: [
                // The lawn from the hose round to the S bend before the bed.
                RaceScene.Section(from: G.puddle.to, to: G.trowel.from - 0.002, surface: G.lawn),
                // Up the trowel leant against the bed: a drop to the lawn on the left.
                RaceScene.Section(from: G.trowel.from - 0.002, to: G.trowel.to, surface: .steel, left: .open,
                                  right: .wall),
                // Along the bed's wooden edge: herbs on the right, the drop on the left.
                RaceScene.Section(from: G.trowel.to, to: 0.2625, surface: .board, left: .open, right: .wall),
                // Round the bed's corner (a watering can on the outside).
                RaceScene.Section(from: 0.2625, to: 0.433, surface: .board),
                // The end of the bed: no sides, then the jump over the paddling pool.
                .ledge(from: 0.433, to: G.pool.from, surface: .board),
                .gap(from: G.pool.from, to: G.pool.to, surface: .plastic),
                // Back on the lawn, through the croquet hoops and round the second S.
                RaceScene.Section(from: G.pool.to, to: G.spread.from, surface: G.lawn),
                // Where the mud spreads once the tap's on.
                RaceScene.Section(from: G.spread.from, to: G.puddle.from, surface: G.lawn,
                                  after: (event: G.tap, surface: G.mud)),
                // The hose's leak: a muddy patch.
                RaceScene.Section(from: G.puddle.from, to: G.puddle.to, surface: G.mud),
            ],
            hazards: [
                // The sprinkler's spray sweeping back across the road toward it, right to left (the right lane
                // first: a bigger offset comes round sooner), shoving you to the right, out of its way.
                RaceScene.Hazard(at: G.sprinkler, lateral: -42, halfLength: 28, halfWidth: 28, period: 150, offset: 0,
                                 warn: 36, active: 24, effect: .knock(200), look: Look.sprinkler),
                RaceScene.Hazard(at: G.sprinkler, lateral: 0, halfLength: 28, halfWidth: 28, period: 150, offset: 12,
                                 warn: 36, active: 24, effect: .knock(200), look: Look.sprinkler),
                RaceScene.Hazard(at: G.sprinkler, lateral: 42, halfLength: 28, halfWidth: 28, period: 150, offset: 24,
                                 warn: 36, active: 24, effect: .knock(200), look: Look.sprinkler),
                // The beach ball rolling across the lawn from the right.
                RaceScene.Hazard(at: G.ball, lateral: 0, halfLength: 30, halfWidth: 66, round: false, period: 180,
                                 offset: 40, warn: 45, active: 24, effect: .knock(-260), look: Look.ball),
            ],
            events: [
                // The tap goes on on lap 2 or 3.
                RaceScene.Event(laps: 2...3, warn: 90),
            ])
    }()

    /// Where Garden Games' parts are, for its art.
    enum GardenGames {
        static let art = "cookout.garden"
        /// The trowel up onto the herb bed, and the middle of the ramps at the bed's end (their lips, 26 further
        /// on, are where the paddling pool starts).
        static let trowel = (from: 0.196, to: 0.214)
        static let ramp = 0.4600
        /// The jump over the paddling pool.
        static let pool = (from: 0.4649, to: 0.4749)
        /// The sprinkler and the beach ball.
        static let sprinkler = 0.040
        static let ball = 0.520
        /// The hose's muddy patch, the stretch the mud spreads over once the tap's on, and the event.
        static let puddle = (from: 0.700, to: 0.745)
        static let spread = (from: 0.650, to: 0.700)
        static let tap = 0
        /// The mown lawn: short enough to drive at full speed (unlike the rough grass verges).
        static let lawn = RaceScene.Surface(.grass)
        /// Mud: it drags and slides a little.
        static let mud = RaceScene.Surface(.gravy, grip: 0.85, speed: 0.78)
    }

    // MARK: 4. Dessert

    /// Dessert on the patio as the sun goes down, the fire pit lit.
    ///
    /// The start is on the dessert table, along its edge (cakes and bowls on the left, the drop to the lawn on the
    /// right), past the chocolate sauce getting squeezed, then up the watermelon slices at the table's end and off
    /// in a jump over the half watermelon onto the log bench. Off the end of the log and round the fire pit on the
    /// flagstones, where marshmallow sticks swing down across the road to the fire. Back along the lawn, round an S
    /// through a tub of ice cream that has tipped over and melts slipperier every lap, and up a baking tray leant
    /// against the table. On lap 2 or 3 a scoop falls off a cone onto the table and that stretch turns slick too.
    static let dessert: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1100, -400), Vec2(1000, -400), Vec2(1000, 300), Vec2(100, 300), Vec2(-150, 520), Vec2(-1100, 520)],
            radii: [260, 350, 350, 200, 200, 260], start: 0.3)
        // Lap fractions (about 5,365 long: 0.01 is about 54).
        let table = 90.0, log = 50.0
        typealias D = Dessert
        let theme = RaceTheme(
            road: RaceRGB(0.62, 0.6, 0.56), kerb: RaceRGB(0.9, 0.55, 0.62), ground: RaceRGB(0.36, 0.55, 0.3),
            groundAlt: RaceRGB(0.32, 0.5, 0.27), barrier: RaceRGB(0.45, 0.42, 0.4), prop: RaceRGB(0.9, 0.42, 0.5),
            propAlt: RaceRGB(0.95, 0.85, 0.75), sky: RaceRGB(0.98, 0.72, 0.55), pattern: .tiles, props: .trees)
        return RaceScene(
            cup: .cookout, order: 3, name: "Dessert", symbol: "moon.stars.fill", theme: theme, track: track,
            art: D.art,
            pieces: [
                // The watermelon slices at the table's end: three ramps across the road, lips at the gap.
                RaceScene.Piece(.ramp, at: D.ramp, lateral: -46),
                RaceScene.Piece(.ramp, at: D.ramp, lateral: 0),
                RaceScene.Piece(.ramp, at: D.ramp, lateral: 46),
            ],
            levels: [
                RaceScene.Level(at: 0.000, height: table),
                // Along the table to its end, then over the watermelon down onto the log.
                RaceScene.Level(at: D.gap.from, height: table),
                RaceScene.Level(at: D.gap.to, height: log),
                RaceScene.Level(at: D.log.to, height: log),
                // Down the log's sawn end onto the flagstones, round the fire and back along the lawn.
                RaceScene.Level(at: D.log.to + 0.030, height: 0),
                RaceScene.Level(at: D.tray.from, height: 0),
                // Up the baking tray onto the table.
                RaceScene.Level(at: D.tray.to, height: table),
            ],
            sections: [
                // The table: plates and cakes on the left, the drop to the lawn on the right.
                RaceScene.Section(from: D.tray.to, to: D.ramp - 0.006, surface: .wood, left: .wall, right: .open),
                // After the scoop falls, a slick of ice cream on the table.
                RaceScene.Section(from: D.scoop.from, to: D.scoop.to, surface: .wood, left: .wall, right: .open,
                                  after: (event: D.drop, surface: .iceCream)),
                // The watermelon slices: no sides, then the jump over the half watermelon.
                .ledge(from: D.ramp - 0.006, to: D.gap.from, surface: .wood),
                .gap(from: D.gap.from, to: D.gap.to, surface: .grass),
                // The log bench, and down its sawn end: no sides.
                .ledge(from: D.gap.to, to: D.log.to + 0.030, surface: .wood),
                // The flagstones round the fire pit: its stones on the right.
                RaceScene.Section(from: D.log.to + 0.030, to: D.firePit.to, surface: .deck),
                // The lawn, then the melted ice cream through the S, and the lawn again.
                RaceScene.Section(from: D.firePit.to, to: D.melt.from, surface: D.lawn),
                RaceScene.Section(from: D.melt.from, to: D.melt.to, surface: .iceCream),
                RaceScene.Section(from: D.melt.to, to: D.tray.from, surface: D.lawn),
                // Up the baking tray.
                RaceScene.Section(from: D.tray.from, to: D.tray.to, surface: .foil),
            ],
            hazards: [
                // The chocolate sauce, squeezed onto the table.
                RaceScene.Hazard(at: D.chocolate, lateral: -20, halfLength: 48, halfWidth: 42, period: 150, offset: 0,
                                 warn: 36, active: 45, effect: .slow, look: Look.chocolate),
                // Marshmallow sticks swinging down across the road round the fire pit, one after another.
                RaceScene.Hazard(at: D.sticks[0], lateral: 0, halfLength: 16, halfWidth: 66, round: false, period: 165,
                                 offset: 0, warn: 40, active: 24, effect: .knock(220), look: Look.marshmallow),
                RaceScene.Hazard(at: D.sticks[1], lateral: 0, halfLength: 16, halfWidth: 66, round: false, period: 165,
                                 offset: 55, warn: 40, active: 24, effect: .knock(220), look: Look.marshmallow),
                RaceScene.Hazard(at: D.sticks[2], lateral: 0, halfLength: 16, halfWidth: 66, round: false, period: 165,
                                 offset: 110, warn: 40, active: 24, effect: .knock(220), look: Look.marshmallow),
            ],
            events: [
                // A scoop falls off a cone onto the table on lap 2 or 3.
                RaceScene.Event(laps: 2...3, warn: 90),
            ])
    }()

    /// Where Dessert's parts are, for its art.
    enum Dessert {
        static let art = "cookout.dessert"
        /// The middle of the watermelon-slice ramps (their lips, 26 further on, are where the gap starts), the jump
        /// over the half watermelon and the log bench it lands on.
        static let ramp = 0.1152
        static let gap = (from: 0.1200, to: 0.1300)
        static let log = (from: 0.1300, to: 0.1600)
        /// The bend round the fire pit, whose middle is at `pit` (world), and the marshmallow sticks round it.
        static let firePit = (from: 0.200, to: 0.420)
        static let pit = Vec2(650, -50)
        static let sticks = [0.255, 0.310, 0.365]
        /// The melted ice cream through the S, and the baking tray back up onto the table.
        static let melt = (from: 0.498, to: 0.594)
        static let tray = (from: 0.778, to: 0.858)
        /// The chocolate sauce; where the scoop lands, and the event that drops it.
        static let chocolate = 0.030
        static let chocolateBottle = (at: 0.030, lateral: -190.0)
        static let scoop = (from: 0.055, to: 0.085)
        static let drop = 0
        /// The mown lawn: full speed (unlike the rough grass verges).
        static let lawn = RaceScene.Surface(.grass)
    }
}
