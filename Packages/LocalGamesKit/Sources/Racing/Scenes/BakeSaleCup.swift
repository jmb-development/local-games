import Foundation
import RealtimeKit

/// The Bake Sale Cup: one afternoon's baking told in four races, in order: Mixing Bowl (weighing out and mixing),
/// Rolling Out (the pastry board and the rolling pin), Into the Oven (the cupcake tin, the icing and the oven) and
/// Sale Table (the trays out on the sale table). It is a cup of its own, in four slots after the twelve classics
/// (`RaceScenes.slots(for: .bakeSale)`).
///
/// It is a cup about powders and goo, and every one of them drives like what it is (`RaceScene.Surface`): flour
/// dunes skid (the tail steps out and a puff of flour trails behind), dough is sticky and slow, icing is slick, a
/// field of sprinkles makes the kart shimmy, and a cooling rack's wires rattle under the wheels with the worktop
/// showing far below between them.
public enum BakeSaleCup {
    /// The finished scenes, in story order.
    public static let scenes: [RaceScene] = [mixingBowl, rollingOut, intoTheOven, saleTable]

    /// What the 3D view draws for each of the cup's hazards (`RaceScene.Hazard.look`), read by `BakeSaleCupArt`.
    public enum Look {
        /// A measuring scoop tipping a heap of flour onto the road: it bogs you down.
        public static let scoop = 1
        /// A spatula scraping round the side of the bowl: a shove toward the bowl's side.
        public static let spatula = 2
        /// A hand cracking an egg over the road: the yolk is a sticky puddle.
        public static let egg = 3
        /// An egg rolling out of the carton across the road.
        public static let rollingEgg = 4
        /// A cookie cutter pressed down into the dough: run into it and you spin.
        public static let cutter = 10
        /// A small rolling pin rolled across the dough by a hand: it shoves you aside.
        public static let pin = 11
        /// A flour sifter shaken over the road: a soft heap that bogs you down.
        public static let sifter = 12
        /// A hand setting a cookie down on the baking sheet.
        public static let cookie = 13
        /// A piping bag squeezing a line of icing across the road: run into it and you spin.
        public static let piping = 20
        /// An oven mitt reaching in for the tray, sweeping across the rack.
        public static let mitt = 21
        /// A puff of hot air from the oven (once the timer has gone): it tosses you up.
        public static let heat = 22
        /// A hand reaching down to take a cake off a tray.
        public static let hand = 30
        /// A cake knife cutting a slice.
        public static let knife = 31
        /// A purse set down on the table: it shoves you aside.
        public static let purse = 32
    }

    /// Afternoon light through the kitchen window, a dusting of flour in the air: cream, honey wood and pale
    /// flour.
    static let theme = RaceTheme(
        road: RaceRGB(0.86, 0.76, 0.6), kerb: RaceRGB(0.9, 0.62, 0.5), ground: RaceRGB(0.95, 0.91, 0.84),
        groundAlt: RaceRGB(0.89, 0.84, 0.75), barrier: RaceRGB(0.78, 0.6, 0.42), prop: RaceRGB(0.98, 0.96, 0.92),
        propAlt: RaceRGB(0.86, 0.55, 0.5), sky: RaceRGB(1, 0.9, 0.74), pattern: .tiles, props: .cups)

    /// `section` with its open sides drawn only `depth` deep (a board held up off the worktop).
    static func held(_ section: RaceScene.Section, _ depth: Double) -> RaceScene.Section {
        var s = section
        s.thickness = depth
        return s
    }

    // MARK: 1. Mixing Bowl

    /// Weighing out and mixing. Out of the start along the worktop, up a wide wooden paddle leant on the outside
    /// of the giant mixing bowl and over its rim, right round inside it through the batter (the stand mixer's
    /// beater turning in the middle, a spatula scraping round the side), back out over the rim and down a second
    /// paddle, through the egg carton chicane (a hand cracks an egg over the road; another egg rolls out across
    /// it), through the flour dunes where the bag spilt (a scoop tips more onto them) and home past a drift of
    /// flour. No jumps: the cup's warm-up. On lap 2 or 3 the mixer is turned up: a second spatula scrapes round,
    /// and flour puffs out over the rim, so the way up the bowl skids.
    static let mixingBowl: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1200, -480), MixingBowl.corners.0, MixingBowl.corners.1, Vec2(150, 360), Vec2(0, 520),
             Vec2(-300, 520), Vec2(-450, 700), Vec2(-1200, 700)],
            radii: [260, MixingBowl.radius, MixingBowl.radius, 180, 180, 180, 180, 260], start: 0.3)
        let m = MixingBowl.self
        return RaceScene(
            cup: .bakeSale, order: 0, name: "Mixing Bowl", symbol: "tornado", theme: mixingTheme, track: track,
            art: m.art,
            // Knobs of butter that slid off the dish on the way home.
            pieces: [RaceScene.Piece(.butter, at: 0.8, lateral: 30), RaceScene.Piece(.butter, at: 0.9, lateral: -25)],
            levels: [
                RaceScene.Level(at: 0.0, height: 0),
                RaceScene.Level(at: m.climb.from, height: 0),
                // Up the outside of the bowl, level over its rim while either edge of the road is still crossing
                // it, down onto the batter once the whole road is inside; out again the same way.
                RaceScene.Level(at: m.climb.from + 0.03, height: m.rim),
                RaceScene.Level(at: m.inside.from, height: m.rim),
                RaceScene.Level(at: m.inside.from + 0.028, height: m.floor),
                RaceScene.Level(at: m.inside.to - 0.028, height: m.floor),
                RaceScene.Level(at: m.inside.to, height: m.rim),
                RaceScene.Level(at: m.out.to, height: m.rim),
                RaceScene.Level(at: m.out.to + 0.028, height: 0),
            ],
            sections: [
                RaceScene.Section(from: 0.967, to: m.climb.from, surface: .wood),
                // Up a wide wooden paddle leant on the outside of the bowl and over its rim: no sides. Floury once
                // the mixer's been turned up.
                held(RaceScene.Section(from: m.climb.from, to: m.inside.from, surface: .wood, left: .open,
                                       right: .open, after: (event: m.turnedUp, surface: .flour)), 14),
                // Right round inside the bowl through the batter (the bowl's side is the wall).
                RaceScene.Section(from: m.inside.from, to: m.inside.to, surface: m.batter),
                // Back over the rim and down a second paddle.
                held(RaceScene.Section(from: m.inside.to, to: m.out.to, surface: .wood, left: .open, right: .open), 14),
                RaceScene.Section(from: m.out.to, to: m.carton.from, surface: .wood),
                // The egg carton chicane (its cardboard walls).
                RaceScene.Section(from: m.carton.from, to: m.carton.to, surface: .paper),
                RaceScene.Section(from: m.carton.to, to: m.dunes.from, surface: .wood),
                // The flour dunes where the bag spilt, through the bend.
                RaceScene.Section(from: m.dunes.from, to: m.dunes.to, surface: .flour),
                RaceScene.Section(from: m.dunes.to, to: m.drift.from, surface: .wood),
                // A drift of flour blown along the worktop.
                RaceScene.Section(from: m.drift.from, to: m.drift.to, surface: .flour),
                RaceScene.Section(from: m.drift.to, to: 0.967, surface: .wood),
            ],
            hazards: [
                // A spatula scraping round the batter, shoving karts out toward the bowl's side (the left: the
                // outside of the bend).
                RaceScene.Hazard(at: 0.235, halfLength: 18, halfWidth: 70, round: false, period: 150, offset: 0,
                                 warn: 40, active: 22, effect: .knock(-240), look: Look.spatula),
                // A hand cracking an egg over the carton chicane: a sticky yolk.
                RaceScene.Hazard(at: 0.55, lateral: 20, halfLength: 36, halfWidth: 36, period: 180, offset: 40,
                                 warn: 40, active: 40, effect: .slow, look: Look.egg),
                // An egg rolling out of the carton across the chicane's exit.
                RaceScene.Hazard(at: 0.595, halfLength: 16, halfWidth: 70, round: false, period: 135, offset: 90,
                                 warn: 36, active: 20, effect: .knock(240), look: Look.rollingEgg),
                // A scoop tipping more flour onto the dunes.
                RaceScene.Hazard(at: 0.682, lateral: -18, halfLength: 40, halfWidth: 40, period: 165, offset: 0,
                                 warn: 40, active: 36, effect: .slow, look: Look.scoop),
                // Once the mixer's turned up: a second spatula, further round.
                RaceScene.Hazard(at: 0.337, halfLength: 18, halfWidth: 70, round: false, period: 120, offset: 60,
                                 warn: 36, active: 22, effect: .knock(-240), event: m.turnedUp, look: Look.spatula),
            ],
            events: [RaceScene.Event(laps: 2...3, warn: 90)])
    }()

    /// Where the Mixing Bowl's pieces are, as lap fractions (the lap is about 5,350 long: 0.01 is about 53).
    enum MixingBowl {
        static let art = "bakeSale.mixingBowl"
        /// The right-hand end of the lap is a half circle of `radius` round the bowl's middle (two corners
        /// `2 * radius` apart, each rounded off by an arc of `radius`), so the road runs right round inside it.
        static let radius = 420.0
        static let corners = (Vec2(700, -480), Vec2(700, 360))
        static var middle: Vec2 { Vec2(corners.0.x - radius, (corners.0.y + corners.1.y) / 2) }
        /// The bowl's rim, out from its middle (the road's outer edge runs `radius + 70` out).
        static let rimRadius = 600.0
        /// Up the bowl's outside, round inside it, and back out over the rim.
        static let climb = (from: 0.05, to: 0.126)
        static let inside = (from: 0.126, to: 0.434)
        static let out = (from: 0.434, to: 0.489)
        static let carton = (from: 0.517, to: 0.61)
        static let dunes = (from: 0.633, to: 0.772)
        static let drift = (from: 0.8275, to: 0.919)
        /// The bowl's rim and the batter's top, above the worktop.
        static let rim = 75.0
        static let floor = 26.0
        /// The mixer being turned up.
        static let turnedUp = 0
        /// Cake batter: thick and sticky.
        static let batter = RaceScene.Surface(.dough, grip: 1.05, speed: 0.84)
    }

    static let mixingTheme = theme

    // MARK: 2. Rolling Out

    /// The pastry board. Off the start across the floured board, through the rolled-out sheet of dough (cookie
    /// cutters pressing down into it, a small rolling pin rolled across it), round the worktop past the baking
    /// sheet where a hand is setting cookies out, up a bread board and along the top of a giant rolling pin lying
    /// on the worktop (no sides at all: a sifter shakes flour onto it), down the far board and home through the flour where the bag was knocked over. On lap 2 or 3 the baker dusts the
    /// dough with flour: it stops being sticky and starts to skid, and a second sifter shakes over the start.
    static let rollingOut: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1050, -450), Vec2(1050, -450), Vec2(1050, 200), Vec2(500, 200), Vec2(300, 700),
             Vec2(-1050, 700)],
            radii: [260, 260, 220, 200, 240, 260], start: 0.3)
        let r = RollingOut.self
        return RaceScene(
            cup: .bakeSale, order: 1, name: "Rolling Out", symbol: "circle.grid.2x1.fill", theme: rollingTheme,
            track: track, art: r.art,
            // Butter softening on the worktop for the next batch.
            pieces: [RaceScene.Piece(.butter, at: 0.27, lateral: -30), RaceScene.Piece(.butter, at: 0.75, lateral: 25)],
            levels: [
                RaceScene.Level(at: 0.0, height: r.board),
                RaceScene.Level(at: 0.228, height: r.board),
                RaceScene.Level(at: 0.25, height: 0),
                RaceScene.Level(at: r.upBoard.from, height: 0),
                // Up the leaning bread board, along the pin's top, down the far board.
                RaceScene.Level(at: r.bridge.from, height: r.pin),
                RaceScene.Level(at: r.bridge.to, height: r.pin),
                RaceScene.Level(at: r.downBoard.to, height: 0),
                RaceScene.Level(at: 0.87, height: 0),
                RaceScene.Level(at: 0.89, height: r.board),
            ],
            sections: [
                // The pastry board: floured, then the rolled-out dough, then plain board.
                RaceScene.Section(from: 0.89, to: r.flour.from, surface: .board),
                RaceScene.Section(from: r.flour.from, to: r.flour.to, surface: .flour),
                RaceScene.Section(from: r.dough.from, to: r.dough.to, surface: .dough,
                                  after: (event: r.dusted, surface: r.flouredDough)),
                RaceScene.Section(from: r.dough.to, to: 0.25, surface: .board),
                RaceScene.Section(from: 0.25, to: r.sheet.from, surface: .wood),
                // The baking sheet, cookies set out on it.
                RaceScene.Section(from: r.sheet.from, to: r.sheet.to, surface: .steel),
                RaceScene.Section(from: r.sheet.to, to: r.upBoard.from, surface: .wood),
                // Up the bread board leaning on the pin: no sides.
                .ledge(from: r.upBoard.from, to: r.bridge.from, surface: .board, thickness: 10),
                // Along the giant rolling pin's top: no sides at all, the worktop far below.
                .ledge(from: r.bridge.from, to: r.bridge.to, surface: .wood, thickness: 10),
                .ledge(from: r.bridge.to, to: r.downBoard.to, surface: .board, thickness: 10),
                RaceScene.Section(from: r.downBoard.to, to: r.spill.from, surface: .wood),
                // Where the flour bag was knocked over.
                RaceScene.Section(from: r.spill.from, to: r.spill.to, surface: .flour),
                RaceScene.Section(from: r.spill.to, to: 0.89, surface: .wood),
            ],
            hazards: [
                // Cookie cutters pressed into the dough, left then right.
                RaceScene.Hazard(at: 0.135, lateral: -28, halfLength: 30, halfWidth: 30, period: 135, offset: 0,
                                 warn: 36, active: 22, effect: .spin, look: Look.cutter),
                RaceScene.Hazard(at: 0.172, lateral: 28, halfLength: 30, halfWidth: 30, period: 135, offset: 66,
                                 warn: 36, active: 22, effect: .spin, look: Look.cutter),
                // A small rolling pin rolled across the end of the dough.
                RaceScene.Hazard(at: 0.205, halfLength: 18, halfWidth: 70, round: false, period: 150, offset: 30,
                                 warn: 40, active: 22, effect: .knock(260), look: Look.pin),
                // A hand setting cookies out on the baking sheet.
                RaceScene.Hazard(at: 0.37, lateral: 24, halfLength: 34, halfWidth: 34, period: 150, offset: 20,
                                 warn: 36, active: 24, effect: .spin, look: Look.cookie),
                // A sifter shaking flour over the rolling pin: it bogs you down (it never shoves you off).
                RaceScene.Hazard(at: 0.63, halfLength: 40, halfWidth: 40, period: 180, offset: 70, warn: 40,
                                 active: 36, effect: .slow, look: Look.sifter),
                // Once the dough's been dusted: a second sifter over the start of the board.
                RaceScene.Hazard(at: 0.07, lateral: 20, halfLength: 40, halfWidth: 40, period: 150, offset: 0,
                                 warn: 40, active: 36, effect: .slow, event: r.dusted, look: Look.sifter),
            ],
            events: [RaceScene.Event(laps: 2...3, warn: 90)])
    }()

    /// Where Rolling Out's pieces are (the lap is about 5,830 long: 0.01 is about 58).
    enum RollingOut {
        static let art = "bakeSale.rollingOut"
        static let flour = (from: 0.035, to: 0.105)
        static let dough = (from: 0.105, to: 0.215)
        static let sheet = (from: 0.335, to: 0.415)
        /// Up the bread board, along the rolling pin and down the far board.
        static let upBoard = (from: 0.505, to: 0.565)
        static let bridge = (from: 0.565, to: 0.665)
        static let downBoard = (from: 0.665, to: 0.72)
        static let spill = (from: 0.76, to: 0.83)
        /// The pastry board's top and the pin's top, above the worktop.
        static let board = 18.0
        static let pin = 120.0
        /// The giant pin's radius: it lies on the worktop, its top under the road.
        static let pinRadius = 60.0
        /// The baker dusting the dough with flour.
        static let dusted = 0
        /// Dough with flour dusted over it: not sticky any more, and it skids.
        static let flouredDough = RaceScene.Surface(.flour, grip: 0.92, speed: 0.88, slide: 0.4)
    }

    static let rollingTheme = RaceTheme(
        road: RaceRGB(0.9, 0.82, 0.66), kerb: RaceRGB(0.86, 0.55, 0.38), ground: RaceRGB(0.95, 0.91, 0.84),
        groundAlt: RaceRGB(0.89, 0.84, 0.75), barrier: RaceRGB(0.74, 0.55, 0.36), prop: RaceRGB(0.98, 0.96, 0.92),
        propAlt: RaceRGB(0.55, 0.7, 0.85), sky: RaceRGB(1, 0.9, 0.74), pattern: .tiles, props: .cups)

    // MARK: 3. Into the Oven

    /// Baking. Off the start along the worktop and up onto the cupcake tin, bumping along its top over the rims
    /// of its cups (risen cupcakes either side), a jump off the tin's end onto the cake board, through the icing being piped across it (slick, and the
    /// piping bag squeezes lines of icing across the road), round the worktop, up onto the open oven door and
    /// along the rack pulled out over it (no sides, the oven glowing beside you, a mitt reaching in for the
    /// tray), down off the door and home. On lap 2 or 3 the timer goes: puffs of hot air roll out of the oven
    /// across the rack, and a second mitt reaches in.
    static let intoTheOven: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1100, -500), Vec2(600, -500), Vec2(1050, -150), Vec2(1050, 300), Vec2(650, 300), Vec2(450, 750),
             Vec2(-300, 750), Vec2(-550, 450), Vec2(-1100, 450)],
            // The bend after the jump off the tin is opened out (280 before): a kart lands from that jump with no say
            // over where it was pointing, and a slow thumb needs room to gather it up before the icing.
            radii: [260, 380, 240, 200, 200, 240, 220, 220, 240], start: 0.35)
        let o = IntoTheOven.self
        var levels: [RaceScene.Level] = [
            RaceScene.Level(at: 0.0, height: 0),
            RaceScene.Level(at: o.tin.from - 0.028, height: 0),
            RaceScene.Level(at: o.tin.from, height: o.tinTop),
        ]
        // The risen cupcakes in the tin's cups: a bump over each, a dip between.
        for k in 0..<o.cups {
            let f = o.tin.from + 0.008 + Double(k) * o.cupPitch
            levels.append(RaceScene.Level(at: f, height: o.tinTop))
            levels.append(RaceScene.Level(at: f + o.cupPitch / 2, height: o.tinTop + o.dome))
        }
        levels += [
            RaceScene.Level(at: o.gap.from - 0.006, height: o.tinTop),
            RaceScene.Level(at: o.gap.from, height: o.tinTop),
            RaceScene.Level(at: o.gap.to, height: o.cakeBoard),
            RaceScene.Level(at: o.icing.to + 0.01, height: o.cakeBoard),
            RaceScene.Level(at: o.icing.to + 0.03, height: 0),
            RaceScene.Level(at: o.door.from, height: 0),
            // Up onto the oven door, up again onto the rack, along it, and down off the door.
            RaceScene.Level(at: o.door.from + 0.018, height: o.doorTop),
            RaceScene.Level(at: o.rack.from - 0.004, height: o.doorTop),
            RaceScene.Level(at: o.rack.from + 0.004, height: o.rackTop),
            RaceScene.Level(at: o.rack.to - 0.004, height: o.rackTop),
            RaceScene.Level(at: o.rack.to + 0.004, height: o.doorTop),
            RaceScene.Level(at: o.door.to - 0.018, height: o.doorTop),
            RaceScene.Level(at: o.door.to, height: 0),
        ]
        return RaceScene(
            cup: .bakeSale, order: 2, name: "Into the Oven", symbol: "oven.fill", theme: ovenTheme, track: track,
            art: o.art,
            pieces: [
                // The tin's end: three ramps across the road, lips at the gap.
                RaceScene.Piece(.ramp, at: o.ramp, lateral: -46),
                RaceScene.Piece(.ramp, at: o.ramp, lateral: 0),
                RaceScene.Piece(.ramp, at: o.ramp, lateral: 46),
            ],
            levels: levels,
            sections: [
                RaceScene.Section(from: 0.88, to: o.tin.from, surface: .wood),
                // Along the cupcake tin's top: no sides (the tin stands on the worktop), its cups' rims bumping
                // under the wheels.
                .ledge(from: o.tin.from, to: o.gap.from, surface: o.tinBumps, thickness: o.tinTop),
                // The jump onto the cake board.
                .gap(from: o.gap.from, to: o.gap.to, surface: .wood),
                // The cake board (its edge drops away on the left), then the icing being piped across the next
                // board along (walled by the cake tins either side).
                RaceScene.Section(from: o.gap.to, to: o.icing.from, surface: .board, left: .open),
                RaceScene.Section(from: o.icing.from, to: o.icing.to, surface: .icing),
                RaceScene.Section(from: o.icing.to, to: o.door.from, surface: .wood),
                // The open oven door and the rack pulled out over it: no sides.
                .ledge(from: o.door.from, to: o.rack.from, surface: .steel, thickness: 12),
                .ledge(from: o.rack.from, to: o.rack.to, surface: .rack, thickness: 6),
                .ledge(from: o.rack.to, to: o.door.to, surface: .steel, thickness: 12),
                RaceScene.Section(from: o.door.to, to: 0.88, surface: .wood),
            ],
            hazards: [
                // The piping bag squeezing lines across the icing, left half then right half.
                RaceScene.Hazard(at: o.icing.from + 0.03, lateral: -28, halfLength: 14, halfWidth: 42, round: false,
                                 period: 135, offset: 0, warn: 36, active: 24, effect: .spin, look: Look.piping),
                RaceScene.Hazard(at: o.icing.from + 0.075, lateral: 28, halfLength: 14, halfWidth: 42, round: false,
                                 period: 135, offset: 66, warn: 36, active: 24, effect: .spin, look: Look.piping),
                // An oven mitt reaching in for the tray, down on the rack.
                RaceScene.Hazard(at: (o.rack.from + o.rack.to) / 2, lateral: 0, halfLength: 34, halfWidth: 40,
                                 period: 165, offset: 30, warn: 40, active: 24, effect: .spin, look: Look.mitt),
                // Once the timer's gone: hot air rolling out of the oven across the rack, and a second mitt on the
                // door.
                RaceScene.Hazard(at: o.rack.from + 0.012, halfLength: 22, halfWidth: 70, round: false, period: 120,
                                 offset: 0, warn: 40, active: 20, effect: .toss(14), event: o.timer, look: Look.heat),
                RaceScene.Hazard(at: o.door.from + 0.012, lateral: 20, halfLength: 34, halfWidth: 36, period: 150,
                                 offset: 80, warn: 40, active: 24, effect: .spin, event: o.timer, look: Look.mitt),
            ],
            events: [RaceScene.Event(laps: 2...3, warn: 90)])
    }()

    /// Where Into the Oven's pieces are (the lap is about 5,830 long: 0.01 is about 58).
    enum IntoTheOven {
        static let art = "bakeSale.oven"
        /// The cupcake tin: `cups` risen cupcakes `cupPitch` apart, standing `dome` over the tin's top.
        static let tin = (from: 0.03, to: 0.145)
        static let cups = 6
        static let cupPitch = 0.0165
        static let tinTop = 45.0
        static let dome = 9.0
        /// The middle of the ramps at the tin's end (their lips, 26 further on, are where the gap starts).
        static let ramp = 0.1456
        static let gap = (from: 0.15, to: 0.159)
        static let cakeBoard = 18.0
        static let icing = (from: 0.17, to: 0.285)
        /// The oven door (open flat) and the rack pulled out over it.
        static let door = (from: 0.505, to: 0.61)
        static let rack = (from: 0.537, to: 0.578)
        static let doorTop = 40.0
        static let rackTop = 58.0
        /// The oven timer going.
        static let timer = 0
        /// The tin's top: a bump over every cup's rolled rim.
        static let tinBumps = RaceScene.Surface(.steel, speed: 0.96, shimmy: 0.05, bumpSpacing: 96)
    }

    static let ovenTheme = RaceTheme(
        road: RaceRGB(0.82, 0.7, 0.56), kerb: RaceRGB(0.88, 0.48, 0.36), ground: RaceRGB(0.94, 0.9, 0.83),
        groundAlt: RaceRGB(0.87, 0.82, 0.73), barrier: RaceRGB(0.55, 0.57, 0.6), prop: RaceRGB(0.97, 0.95, 0.9),
        propAlt: RaceRGB(0.88, 0.48, 0.36), sky: RaceRGB(1, 0.86, 0.68), pattern: .tiles, props: .cups)

    // MARK: 4. Sale Table

    /// The bake sale. Off the start along the sale table between trays of cakes and their price cards, through
    /// a field of sprinkles from a tipped jar (a hand reaching down for a cupcake), round the trays, through the
    /// glaze running off a cake (slick) and past a purse being set down, then down the long side: up a cake stand
    /// and off its edge in a jump onto a baking tray (a knife cutting slices of traybake), along the cooling racks
    /// set out on the table (wire bars, no sides), and home past more hands reaching for the cakes and along a
    /// long bread board laid across two cake tins (no sides). On lap 2 or 3 the rush comes: another hand reaches in at
    /// the start, and the sprinkles spread down the home straight.
    static let saleTable: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-900, -450), Vec2(350, -450), Vec2(600, -650), Vec2(1000, -650), Vec2(1000, 200),
             Vec2(700, 700), Vec2(-900, 700)],
            radii: [260, 220, 220, 260, 260, 260, 260], start: 0.35)
        let t = SaleTable.self
        return RaceScene(
            cup: .bakeSale, order: 3, name: "Sale Table", symbol: "basket.fill", theme: saleTheme, track: track,
            art: t.art,
            pieces: [
                RaceScene.Piece(.ramp, at: t.ramp, lateral: -46),
                RaceScene.Piece(.ramp, at: t.ramp, lateral: 0),
                RaceScene.Piece(.ramp, at: t.ramp, lateral: 46),
            ],
            levels: [
                RaceScene.Level(at: 0.0, height: 0),
                RaceScene.Level(at: t.stand.from, height: 0),
                // Up the cake stand, off its edge onto the tray.
                RaceScene.Level(at: t.stand.from + 0.03, height: t.standTop),
                RaceScene.Level(at: t.gap.from, height: t.standTop),
                RaceScene.Level(at: t.gap.to, height: t.trayTop),
                RaceScene.Level(at: t.tray.to - 0.01, height: t.trayTop),
                // Up onto the cooling racks, along them and down.
                RaceScene.Level(at: t.racks.from, height: t.rackTop),
                RaceScene.Level(at: t.racks.to, height: t.rackTop),
                RaceScene.Level(at: t.racks.to + 0.022, height: 0),
                // Up onto the long bread board laid across two cake tins for the home straight, and down off it.
                RaceScene.Level(at: t.home.from - 0.022, height: 0),
                RaceScene.Level(at: t.home.from, height: t.boardTop),
                RaceScene.Level(at: t.home.to, height: t.boardTop),
                RaceScene.Level(at: t.home.to + 0.022, height: 0),
            ],
            sections: [
                RaceScene.Section(from: t.home.to, to: t.sprinkles.from, surface: .cloth),
                // The tipped jar's sprinkles.
                RaceScene.Section(from: t.sprinkles.from, to: t.sprinkles.to, surface: .sprinkles),
                RaceScene.Section(from: t.sprinkles.to, to: t.glaze.from, surface: .cloth),
                // Glaze run off a cake: slick.
                RaceScene.Section(from: t.glaze.from, to: t.glaze.to, surface: .icing),
                RaceScene.Section(from: t.glaze.to, to: t.stand.from, surface: .cloth),
                // Up the cake stand (a doily over its top): no sides.
                .ledge(from: t.stand.from, to: t.gap.from, surface: .paper, thickness: 16),
                .gap(from: t.gap.from, to: t.gap.to, surface: .cloth),
                // The baking tray (its lip is the wall).
                RaceScene.Section(from: t.gap.to, to: t.tray.to, surface: .steel),
                // The cooling racks: wire bars, no sides.
                .ledge(from: t.tray.to, to: t.racks.to, surface: .rack, thickness: 6),
                RaceScene.Section(from: t.racks.to, to: t.home.from, surface: .cloth),
                // The home straight along a long bread board laid across two cake tins: no sides. Sprinkly once the
                // rush has knocked the jar along.
                held(RaceScene.Section(from: t.home.from, to: t.home.to, surface: .board, left: .open, right: .open,
                                       after: (event: t.rush, surface: .sprinkles)), 14),
            ],
            hazards: [
                // A hand reaching down for a cupcake over the sprinkles.
                RaceScene.Hazard(at: 0.075, lateral: -22, halfLength: 38, halfWidth: 38, period: 150, offset: 0,
                                 warn: 40, active: 24, effect: .spin, look: Look.hand),
                // A purse set down on the table: a shove toward the trays on the right.
                RaceScene.Hazard(at: 0.4355, halfLength: 34, halfWidth: 70, round: false, period: 165, offset: 50,
                                 warn: 40, active: 22, effect: .knock(250), look: Look.purse),
                // A knife cutting slices of traybake.
                RaceScene.Hazard(at: (t.gap.to + t.tray.to) / 2 + 0.012, lateral: 24, halfLength: 12,
                                 halfWidth: 46, round: false, period: 120, offset: 30, warn: 36, active: 22,
                                 effect: .spin, look: Look.knife),
                // More hands reaching for the cakes round the last bend.
                RaceScene.Hazard(at: 0.768, lateral: 24, halfLength: 38, halfWidth: 38, period: 150, offset: 75,
                                 warn: 40, active: 24, effect: .spin, look: Look.hand),
                // Once the rush comes: another hand at the start.
                RaceScene.Hazard(at: 0.9525, lateral: -24, halfLength: 38, halfWidth: 38, period: 135, offset: 0,
                                 warn: 40, active: 24, effect: .spin, event: t.rush, look: Look.hand),
            ],
            events: [RaceScene.Event(laps: 2...3, warn: 90)])
    }()

    /// Where Sale Table's pieces are (the lap is about 5,780 long: 0.01 is about 58).
    enum SaleTable {
        static let art = "bakeSale.saleTable"
        static let sprinkles = (from: 0.015, to: 0.11)
        static let glaze = (from: 0.288, to: 0.372)
        /// The cake stand, the jump off its edge (the middle of the ramps, their lips 26 further on at the gap),
        /// the baking tray and the cooling racks, all down the long straight.
        static let stand = (from: 0.52, to: 0.567)
        static let ramp = 0.5624
        static let gap = (from: 0.567, to: 0.5765)
        static let tray = (from: 0.5765, to: 0.635)
        static let racks = (from: 0.648, to: 0.7195)
        static let home = (from: 0.799, to: 0.893)
        static let standTop = 62.0
        static let trayTop = 22.0
        static let rackTop = 40.0
        static let boardTop = 34.0
        /// The rush of customers.
        static let rush = 0
    }

    static let saleTheme = RaceTheme(
        road: RaceRGB(0.95, 0.93, 0.88), kerb: RaceRGB(0.88, 0.58, 0.62), ground: RaceRGB(0.95, 0.91, 0.84),
        groundAlt: RaceRGB(0.88, 0.83, 0.74), barrier: RaceRGB(0.7, 0.52, 0.36), prop: RaceRGB(0.98, 0.96, 0.92),
        propAlt: RaceRGB(0.55, 0.72, 0.62), sky: RaceRGB(1, 0.9, 0.76), pattern: .tiles, props: .cups)
}
