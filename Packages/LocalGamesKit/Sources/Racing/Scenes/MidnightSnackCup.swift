import Foundation
import RealtimeKit

/// The Midnight Snack Cup: the kitchen at night, lit by the open fridge and the warm lights under the cabinets,
/// told in four races in order: Fridge Door (the shelves inside the open door, bottles and jars for walls),
/// Freezer Drawer (packed snow, ice-cube bumps and a jump off the ice tray), Pantry Shelf (canyons of cereal boxes,
/// a spilled-cereal field and a jump off the toaster) and Kitchen Counter (through the microwave on its turntable,
/// past the oven clock and a puddle of spilled milk, round a sleeping cat and home by the night-light). Each takes
/// a classic Midnight Snack Cup slot (`RaceScenes.slots`).
///
/// The karts are tiny, as in the other scene cups: the 140-wide road is about the width of a door shelf, a milk
/// bottle is a tower and a cereal box a cliff. Giant people only ever show as a hand reaching in.
///
/// The surfaces are what they look like and drive like it: frosty shelves slide (`RaceScene.Surface.frost`),
/// packed snow drags and crunches (`snow`), spilled milk skates (`milk`), spilled cereal shakes the nose about
/// (`cereal`).
public enum MidnightSnackCup {
    /// The finished scenes, in story order.
    public static let scenes: [RaceScene] = [fridgeDoor, freezerDrawer, pantryShelf, kitchenCounter]

    /// What the 3D view draws for each of the cup's hazards and platforms (`RaceScene.Hazard.look`,
    /// `RaceScene.Platform.look`), read by `MidnightSnackCupArt`.
    public enum Look {
        /// A giant hand reaching in to lift a bottle off the shelf and set it back.
        public static let handBottle = 1
        /// Eggs rolling out of the egg tray across the road.
        public static let rollingEgg = 2
        /// A bottle that tips over on its side and rolls across the shelf.
        public static let rollingBottle = 3
        /// An ice-cream scoop digging into the packed snow.
        public static let scoop = 10
        /// Ice cubes tumbling across the road from the ice maker.
        public static let tumblingCubes = 11
        /// A giant hand pulling a cereal box off the shelf, sweeping across the road.
        public static let handBox = 20
        /// Cereal pouring from a tipped box: a heap that holds you up.
        public static let pouringCereal = 21
        /// A slice of toast popping up out of the toaster's slot.
        public static let toast = 22
        /// A giant hand reaching for the cookies, sweeping across the road.
        public static let handCookie = 30
        /// A giant hand setting a mug of cocoa down on the counter.
        public static let handMug = 31
        /// A tea towel mopping up the milk, wiping across the road.
        public static let towel = 32
        /// The microwave's glass turntable (a platform).
        public static let turntable = 33
    }

    /// The night kitchen's colours (the track cards and the minimap): cold fridge white, freezer blue, the warm
    /// wood of the counter under its lights, and a night sky.
    public static let theme = RaceTheme(
        road: RaceRGB(0.78, 0.84, 0.9), kerb: RaceRGB(0.36, 0.55, 0.8), ground: RaceRGB(0.5, 0.56, 0.68),
        groundAlt: RaceRGB(0.45, 0.51, 0.63), barrier: RaceRGB(0.86, 0.9, 0.95), prop: RaceRGB(0.93, 0.95, 0.98),
        propAlt: RaceRGB(0.95, 0.74, 0.42), sky: RaceRGB(0.3, 0.38, 0.58), pattern: .tiles, props: .cups)

    // MARK: 1. Fridge Door

    /// The fridge door, swung wide open, its light on. The start is in the bottom door bin among the bottles, where
    /// a hand keeps reaching in for the milk. Up the egg tray (eggs roll out of it) onto the middle shelf, over the
    /// butter dish's lid, through a chicane between two tall bottles, up onto the top shelf along the door's open
    /// edge (a bottle tips and rolls across), and down the door's moulded rim back to the bottom bin. Every shelf is
    /// frosty: it slides. On lap 2 or 3 the milk bottle drips and the bin by the start turns to a slippery puddle.
    static let fridgeDoor: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1050, -450), Vec2(1050, -450), Vec2(1050, 450), Vec2(250, 450), Vec2(0, 220), Vec2(-250, 450),
             Vec2(-1050, 450)],
            radii: [280, 280, 280, 200, 160, 200, 280], start: 0.3)
        // Lap fractions (about 5,630 long: 0.01 is about 56).
        typealias F = FridgeDoor
        return RaceScene(
            cup: .midnight, order: 0, name: "Fridge Door", symbol: "refrigerator.fill", theme: F.theme, track: track,
            art: F.art,
            pieces: [
                // A pat of butter dropped in the bottom bin, and a meatball rolled out of last night's leftovers.
                RaceScene.Piece(.butter, at: F.butter, lateral: -28),
                RaceScene.Piece(.meatball, at: F.meatball, lateral: -30),
            ],
            levels: [
                RaceScene.Level(at: 0.000, height: F.bin),
                // Up the egg tray onto the middle shelf.
                RaceScene.Level(at: F.eggTray.from, height: F.bin),
                RaceScene.Level(at: F.eggTray.to, height: F.middle),
                // Up the step to the top shelf after the chicane.
                RaceScene.Level(at: F.step.from, height: F.middle),
                RaceScene.Level(at: F.step.to, height: F.top),
                // Down the door's moulded rim to the bottom bin.
                RaceScene.Level(at: F.rim.from, height: F.top),
                RaceScene.Level(at: F.rim.to, height: F.bin),
            ],
            sections: [
                // The bottom bin: frosty, bottles for walls.
                RaceScene.Section(from: F.rim.to, to: F.drip.from, surface: .frost),
                // Where the milk drips once the bottle starts dripping.
                RaceScene.Section(from: F.drip.from, to: F.drip.to, surface: .frost,
                                  after: (event: F.milkDrips, surface: .milk)),
                RaceScene.Section(from: F.drip.to, to: F.eggTray.from, surface: .frost),
                // The egg tray: moulded plastic cups, bumpy.
                RaceScene.Section(from: F.eggTray.from, to: F.eggTray.to, surface: F.eggCups),
                // The middle shelf, round the corner to the butter dish.
                RaceScene.Section(from: F.eggTray.to, to: F.butterLid.from, surface: .frost),
                // Over the butter dish's lid: no sides.
                .ledge(from: F.butterLid.from, to: F.butterLid.to, surface: .ceramic, thickness: 22),
                // The chicane between the bottles, and the step up.
                RaceScene.Section(from: F.butterLid.to, to: F.topShelf.from, surface: .frost),
                // The top shelf along the door's open edge (on the right).
                RaceScene.Section(from: F.topShelf.from, to: F.topShelf.to, surface: .frost, left: .wall, right: .open),
                RaceScene.Section(from: F.topShelf.to, to: F.rim.from, surface: .frost),
                // Down the moulded rim: smooth white plastic.
                RaceScene.Section(from: F.rim.from, to: F.rim.to, surface: .ceramic),
            ],
            hazards: [
                // A hand reaching in for the milk bottle, lifting it out and setting it back.
                RaceScene.Hazard(at: 0.100, lateral: -28, halfLength: 34, halfWidth: 34, period: 165, offset: 0,
                                 warn: 40, active: 24, effect: .spin, look: Look.handBottle),
                // Eggs rolling out of the tray across the road, one way and then the other.
                RaceScene.Hazard(at: 0.306, halfLength: 16, halfWidth: 70, round: false, period: 135, offset: 0,
                                 warn: 36, active: 20, effect: .knock(240), look: Look.rollingEgg),
                RaceScene.Hazard(at: 0.330, halfLength: 16, halfWidth: 70, round: false, period: 135, offset: 65,
                                 warn: 36, active: 20, effect: .knock(-240), look: Look.rollingEgg),
                // A bottle tipping over on the top shelf and rolling across, away from the open edge.
                RaceScene.Hazard(at: 0.700, halfLength: 18, halfWidth: 70, round: false, period: 150, offset: 40,
                                 warn: 40, active: 20, effect: .knock(-240), look: Look.rollingBottle),
                // Once the milk drips, the hand comes back for the juice on the other side of the bin.
                RaceScene.Hazard(at: 0.160, lateral: 28, halfLength: 34, halfWidth: 34, period: 150, offset: 30,
                                 warn: 40, active: 24, effect: .spin, event: F.milkDrips, look: Look.handBottle),
            ],
            events: [
                // The milk starts dripping on lap 2 or 3.
                RaceScene.Event(laps: 2...3, warn: 90),
            ])
    }()

    /// Where Fridge Door's parts are, for its art and tests.
    enum FridgeDoor {
        static let art = "midnight.fridge"
        /// Cold fridge white and blue.
        static let theme = MidnightSnackCup.theme
        /// Heights of the bottom bin, the middle shelf and the top shelf.
        static let bin = 40.0, middle = 100.0, top = 160.0
        /// The egg tray up to the middle shelf, the butter dish's lid, the step to the top shelf, the top shelf's
        /// open stretch and the moulded rim back down.
        static let eggTray = (from: 0.290, to: 0.345)
        static let butterLid = (from: 0.440, to: 0.505)
        static let step = (from: 0.630, to: 0.665)
        static let topShelf = (from: 0.665, to: 0.730)
        static let rim = (from: 0.790, to: 0.850)
        /// Where the milk drips once it starts, and the event.
        static let drip = (from: 0.040, to: 0.090)
        static let milkDrips = 0
        /// The two tall bottles of the chicane (lap fraction, lateral: both on the inside of the jink).
        static let chicane = [(at: 0.545, lateral: 200.0), (at: 0.600, lateral: 200.0)]
        /// The butter pat and the meatball in the bottom bin.
        static let butter = 0.190
        static let meatball = 0.965
        /// The egg tray's moulded cups: a bump under every cup.
        static let eggCups = RaceScene.Surface(.ceramic, speed: 0.95, shimmy: 0.04, bumpSpacing: 22)
    }

    // MARK: 2. Freezer Drawer

    /// The freezer drawer, pulled out, cold mist pouring over its edge. The start is on packed snow, then through a
    /// field of ice cubes frozen into it (the road humps over every one, and the ice maker sends more tumbling
    /// across), round onto the ice-cube tray (slick frost, the tray's dividers for walls) and off its end in a jump
    /// onto a frosted bag of peas. Down the bag, between the ice-cream tub and a box of frozen waffles, where a
    /// scoop digs in, and round the bottom of the drawer on snow. On lap 2 or 3 the ice maker dumps a fresh load:
    /// cubes tumble across the start straight and the far corner freezes into a sheet of ice.
    static let freezerDrawer: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1000, -500), Vec2(300, -500), Vec2(600, -200), Vec2(1000, -200), Vec2(1000, 500), Vec2(-300, 500),
             Vec2(-600, 200), Vec2(-1000, 200)],
            radii: [260, 200, 200, 240, 240, 200, 200, 220], start: 0.4)
        // Lap fractions (about 5,200 long: 0.01 is about 52).
        typealias Z = FreezerDrawer
        var levels = [RaceScene.Level(at: 0.000, height: Z.snow)]
        // The ice-cube field: the road humps over a cube every `bumpEvery`.
        for k in 0..<Z.cubeBumps {
            let at = Z.cubes.from + Double(k) * Z.bumpEvery
            levels.append(RaceScene.Level(at: at, height: Z.snow))
            levels.append(RaceScene.Level(at: at + Z.bumpEvery / 2, height: Z.snow + Z.bump))
        }
        levels += [
            RaceScene.Level(at: Z.cubes.to, height: Z.snow),
            // Up onto the ice-cube tray, along it, and off its end onto the bag of peas.
            RaceScene.Level(at: Z.trayClimb.from, height: Z.snow),
            RaceScene.Level(at: Z.trayClimb.to, height: Z.tray),
            RaceScene.Level(at: Z.gap.from, height: Z.tray),
            RaceScene.Level(at: Z.gap.to, height: Z.bag),
            // Down the bag onto the snow.
            RaceScene.Level(at: Z.bagEnd.from, height: Z.bag),
            RaceScene.Level(at: Z.bagEnd.to, height: Z.snow),
        ]
        return RaceScene(
            cup: .midnight, order: 1, name: "Freezer Drawer", symbol: "snowflake", theme: Z.theme, track: track,
            art: Z.art,
            pieces: [
                // The ice tray's end: three ramps across the road, lips at the gap.
                RaceScene.Piece(.ramp, at: Z.ramp, lateral: -46),
                RaceScene.Piece(.ramp, at: Z.ramp, lateral: 0),
                RaceScene.Piece(.ramp, at: Z.ramp, lateral: 46),
            ],
            levels: levels,
            sections: [
                // Packed snow from the start round to the tray.
                RaceScene.Section(from: Z.iceSheet.to, to: Z.trayClimb.from, surface: .snow),
                // Up the tray and along it: frost, its dividers for walls round the corner.
                RaceScene.Section(from: Z.trayClimb.from, to: Z.trayEnd, surface: .frost),
                // The tray's last stretch: no sides, then the jump.
                .ledge(from: Z.trayEnd, to: Z.gap.from, surface: .frost),
                .gap(from: Z.gap.from, to: Z.gap.to, surface: .snow),
                // The frosted bag of peas: no sides.
                .ledge(from: Z.gap.to, to: Z.bagEnd.to, surface: Z.peasBag),
                // Between the ice-cream tub and the waffle box, and round the bottom of the drawer.
                RaceScene.Section(from: Z.bagEnd.to, to: Z.iceSheet.from, surface: .snow),
                // The far corner: snow, a sheet of ice once the ice maker has dumped its load.
                RaceScene.Section(from: Z.iceSheet.from, to: Z.iceSheet.to, surface: .snow,
                                  after: (event: Z.iceMaker, surface: .frost)),
            ],
            hazards: [
                // An ice-cream scoop digging into the snow, on the left and later on the right.
                RaceScene.Hazard(at: 0.085, lateral: 26, halfLength: 32, halfWidth: 32, period: 150, offset: 0,
                                 warn: 40, active: 22, effect: .spin, look: Look.scoop),
                RaceScene.Hazard(at: 0.690, lateral: -26, halfLength: 32, halfWidth: 32, period: 150, offset: 70,
                                 warn: 40, active: 22, effect: .spin, look: Look.scoop),
                // Ice cubes tumbling across the cube field from the ice maker.
                RaceScene.Hazard(at: 0.200, halfLength: 18, halfWidth: 70, round: false, period: 150, offset: 30,
                                 warn: 40, active: 20, effect: .knock(240), look: Look.tumblingCubes),
                // The fresh load: cubes across the start straight.
                RaceScene.Hazard(at: 0.030, halfLength: 18, halfWidth: 70, round: false, period: 135, offset: 0,
                                 warn: 40, active: 20, effect: .knock(-240), event: Z.iceMaker,
                                 look: Look.tumblingCubes),
                RaceScene.Hazard(at: 0.100, halfLength: 18, halfWidth: 70, round: false, period: 135, offset: 60,
                                 warn: 40, active: 20, effect: .knock(240), event: Z.iceMaker,
                                 look: Look.tumblingCubes),
            ],
            events: [
                // The ice maker dumps a load on lap 2 or 3.
                RaceScene.Event(laps: 2...3, warn: 90),
            ])
    }()

    /// Where Freezer Drawer's parts are, for its art and tests.
    enum FreezerDrawer {
        static let art = "midnight.freezer"
        /// Snow white and ice blue.
        static let theme: RaceTheme = {
            var t = MidnightSnackCup.theme
            t.road = RaceRGB(0.9, 0.93, 0.97)
            t.kerb = RaceRGB(0.45, 0.66, 0.86)
            return t
        }()
        /// Heights of the snow, an ice cube's hump, the ice tray and the bag of peas.
        static let snow = 20.0, bump = 11.0, tray = 72.0, bag = 44.0
        /// The ice-cube field and its humps.
        static let cubes = (from: 0.135, to: 0.255)
        static let bumpEvery = 0.015
        static let cubeBumps = 8
        /// Up the ice tray, the end of its walled part, the middle of the ramps at its end (their lips, 26 further
        /// on, are where the gap starts), the jump, and down the bag's end.
        static let trayClimb = (from: 0.330, to: 0.368)
        static let trayEnd = 0.455
        static let ramp = 0.4600
        static let gap = (from: 0.4650, to: 0.4770)
        static let bagEnd = (from: 0.545, to: 0.585)
        /// The far corner that freezes over, and the event that does it.
        static let iceSheet = (from: 0.760, to: 0.840)
        static let iceMaker = 0
        /// The frosted bag of peas: crinkly and a little slick.
        static let peasBag = RaceScene.Surface(.foil, grip: 0.85, slide: 0.12)
        /// The ice-cream tub and the waffle box either side of the S (lap fraction, lateral).
        static let tub = (at: 0.655, lateral: -330.0)
        static let waffles = (at: 0.705, lateral: 285.0)
    }

    // MARK: 3. Pantry Shelf

    /// The pantry, the light from the hall spilling in. The start is on the pantry shelf, round two tight U-bends
    /// in a canyon of cereal boxes where a hand keeps pulling boxes out, into a field of cereal from a box that
    /// tipped over (crunchy and bumpy; more pours from it now and then), down a leaning chopping board to the
    /// counter, and along it to the toaster: up its side, along the top past the slots (toast pops up and can flip
    /// you), and off its end in a jump onto the bread board. Back up a flattened cereal box to the shelf. On lap 2
    /// or 3 another box tips over and the canyon floor fills with cereal too.
    static let pantryShelf: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1050, -450), Vec2(-250, -450), Vec2(-250, -120), Vec2(450, -120), Vec2(450, -450),
             Vec2(1050, -450), Vec2(1050, 500), Vec2(-1050, 500)],
            radii: [240, 160, 160, 160, 160, 240, 260, 260], start: 0.5)
        // Lap fractions (about 6,050 long: 0.01 is about 60).
        typealias P = PantryShelf
        return RaceScene(
            cup: .midnight, order: 2, name: "Pantry Shelf", symbol: "cabinet.fill", theme: P.theme, track: track,
            art: P.art,
            pieces: [
                // The toaster's end: three ramps across the road, lips at the gap.
                RaceScene.Piece(.ramp, at: P.ramp, lateral: -46),
                RaceScene.Piece(.ramp, at: P.ramp, lateral: 0),
                RaceScene.Piece(.ramp, at: P.ramp, lateral: 46),
            ],
            levels: [
                RaceScene.Level(at: 0.000, height: P.shelf),
                // Down the chopping board to the counter.
                RaceScene.Level(at: P.board.from, height: P.shelf),
                RaceScene.Level(at: P.board.to, height: 0),
                // Up the toaster's side, along its top, off the end onto the bread board.
                RaceScene.Level(at: P.toasterClimb.from, height: 0),
                RaceScene.Level(at: P.toasterClimb.to, height: P.toaster),
                RaceScene.Level(at: P.gap.from, height: P.toaster),
                RaceScene.Level(at: P.gap.to, height: P.breadBoard),
                RaceScene.Level(at: P.breadBoardEnd, height: P.breadBoard),
                RaceScene.Level(at: P.breadBoardEnd + 0.02, height: 0),
                // Up the flattened cereal box to the shelf.
                RaceScene.Level(at: P.box.from, height: 0),
                RaceScene.Level(at: P.box.to, height: P.shelf),
            ],
            sections: [
                // The canyon of cereal boxes, round the two U-bends.
                RaceScene.Section(from: P.box.to, to: P.canyonSpill.from, surface: .wood),
                // The canyon floor between the bends: cereal once the second box tips.
                RaceScene.Section(from: P.canyonSpill.from, to: P.canyonSpill.to, surface: .wood,
                                  after: (event: P.secondBox, surface: .cereal)),
                RaceScene.Section(from: P.canyonSpill.to, to: P.field.from, surface: .wood),
                // The spilled cereal.
                RaceScene.Section(from: P.field.from, to: P.field.to, surface: .cereal),
                RaceScene.Section(from: P.field.to, to: P.board.from, surface: .wood),
                // Down the leaning chopping board.
                RaceScene.Section(from: P.board.from, to: P.board.to, surface: .board),
                // The counter to the toaster.
                RaceScene.Section(from: P.board.to, to: P.toasterClimb.from, surface: .wood),
                // Up the toaster's side and along its top: brushed steel, no sides.
                .ledge(from: P.toasterClimb.from, to: P.gap.from, surface: .steel),
                .gap(from: P.gap.from, to: P.gap.to, surface: .wood),
                // The bread board, then the counter.
                .ledge(from: P.gap.to, to: P.breadBoardEnd, surface: .board, thickness: P.breadBoard),
                RaceScene.Section(from: P.breadBoardEnd, to: P.box.from, surface: .wood),
                // Up the flattened cereal box.
                RaceScene.Section(from: P.box.from, to: P.box.to, surface: .paper),
            ],
            hazards: [
                // A hand pulling a box off the shelf, sweeping across the canyon.
                RaceScene.Hazard(at: 0.160, halfLength: 22, halfWidth: 70, round: false, period: 165, offset: 0,
                                 warn: 42, active: 20, effect: .knock(-250), look: Look.handBox),
                // Cereal pouring from the tipped box onto the field: a heap that holds you up.
                RaceScene.Hazard(at: P.pour, lateral: -24, halfLength: 44, halfWidth: 40, period: 150, offset: 20,
                                 warn: 36, active: 45, effect: .slow, look: Look.pouringCereal),
                // Toast popping up out of the toaster's slots, one and then the other.
                RaceScene.Hazard(at: P.slots[0], lateral: -30, halfLength: 22, halfWidth: 26, round: false,
                                 period: 120, offset: 0, warn: 36, active: 20, effect: .toss(16), look: Look.toast),
                RaceScene.Hazard(at: P.slots[1], lateral: 30, halfLength: 22, halfWidth: 26, round: false,
                                 period: 120, offset: 60, warn: 36, active: 20, effect: .toss(16), look: Look.toast),
                // The second box tipping: cereal pours into the canyon too.
                RaceScene.Hazard(at: 0.120, lateral: 24, halfLength: 44, halfWidth: 40, period: 150, offset: 80,
                                 warn: 36, active: 45, effect: .slow, event: P.secondBox, look: Look.pouringCereal),
            ],
            events: [
                // The second box tips over on lap 2 or 3.
                RaceScene.Event(laps: 2...3, warn: 90),
            ])
    }()

    /// Where Pantry Shelf's parts are, for its art and tests.
    enum PantryShelf {
        static let art = "midnight.pantry"
        /// Pantry wood and cereal gold under the hall light.
        static let theme: RaceTheme = {
            var t = MidnightSnackCup.theme
            t.road = RaceRGB(0.8, 0.66, 0.46)
            t.kerb = RaceRGB(0.84, 0.6, 0.34)
            t.barrier = RaceRGB(0.93, 0.89, 0.8)
            return t
        }()
        /// Heights of the pantry shelf, the toaster's top and the bread board.
        static let shelf = 50.0, toaster = 84.0, breadBoard = 16.0
        /// The canyon floor that fills with cereal, the spilled-cereal field and where it pours.
        static let canyonSpill = (from: 0.105, to: 0.195)
        static let field = (from: 0.255, to: 0.380)
        static let pour = 0.300
        /// Down the chopping board to the counter.
        static let board = (from: 0.385, to: 0.430)
        /// Up the toaster's side, its slots, the middle of the ramps at its end (their lips, 26 further on, are
        /// where the gap starts), the jump, and the end of the bread board.
        static let toasterClimb = (from: 0.620, to: 0.655)
        static let slots = [0.676, 0.698]
        static let ramp = 0.7157
        static let gap = (from: 0.7200, to: 0.7320)
        static let breadBoardEnd = 0.765
        /// Up the flattened cereal box back to the shelf.
        static let box = (from: 0.850, to: 0.900)
        /// The event that tips the second box.
        static let secondBox = 0
    }

    // MARK: 4. Kitchen Counter

    /// Back along the counter, the under-cabinet lights warm on the worktop. The start is past the night-light
    /// glowing by the backsplash, where a hand reaches across for the cookies, then a tight swerve round the cookie
    /// jar and past a pat of butter someone dropped. Through the open microwave over its
    /// glass turntable (it carries you round as it turns), along the oven's front past its glowing clock, where a
    /// glass of milk has gone over: a slippery puddle, with a spoon to jump from on the outside line, along the open
    /// edge, for the brave. Round a hairpin past the cat asleep on the counter, where a hand sets a mug of cocoa down,
    /// and home. On lap 2 or 3 the milk carton tips over on the home straight and a tea towel comes to mop it up.
    static let kitchenCounter: RaceScene = {
        let track = RaceScene.filleted(
            [Vec2(-1100, -450), Vec2(-80, -450), Vec2(110, -280), Vec2(300, -450), Vec2(650, -450), Vec2(1000, -100),
             Vec2(1000, 500), Vec2(200, 500), Vec2(-50, 230), Vec2(-300, 500), Vec2(-650, 230), Vec2(-1100, 230)],
            radii: [220, 140, 130, 140, 200, 220, 240, 160, 140, 140, 160, 220], start: 0.3)
        // Lap fractions (about 5,590 long: 0.01 is about 56).
        typealias K = KitchenCounter
        return RaceScene(
            cup: .midnight, order: 3, name: "Kitchen Counter", symbol: "microwave.fill", theme: K.theme, track: track,
            art: K.art,
            pieces: [
                // The oven-clock dash: a spoon on the outside line, its lip at the milk's edge.
                RaceScene.Piece(.ramp, at: K.dashRamp, lateral: K.dashLateral),
                // A pat of butter dropped off someone's toast, past the cookie jar.
                RaceScene.Piece(.butter, at: K.butter, lateral: 28),
            ],
            levels: [
                RaceScene.Level(at: 0.000, height: 0),
                // Up the microwave's door into it, across the turntable and out again.
                RaceScene.Level(at: K.microwaveIn.from, height: 0),
                RaceScene.Level(at: K.microwaveIn.to, height: K.floor),
                RaceScene.Level(at: K.turntable.from, height: K.floor),
                RaceScene.Level(at: K.turntable.to, height: K.floor),
                RaceScene.Level(at: K.microwaveOut.from, height: K.floor),
                RaceScene.Level(at: K.microwaveOut.to, height: 0),
            ],
            sections: [
                // The counter past the night-light.
                RaceScene.Section(from: K.spread.to, to: K.microwaveIn.from, surface: .wood),
                // Into the microwave: its enamel floor, its sides for walls.
                RaceScene.Section(from: K.microwaveIn.from, to: K.turntable.from, surface: .ceramic),
                // The turntable: only the glass plate to drive on.
                .gap(from: K.turntable.from, to: K.turntable.to, surface: .ceramic),
                RaceScene.Section(from: K.turntable.to, to: K.microwaveOut.to, surface: .ceramic),
                // The counter round to the oven.
                RaceScene.Section(from: K.microwaveOut.to, to: K.oven.from, surface: .wood),
                // Along the oven's front past the clock: the drop to the floor on the right.
                RaceScene.Section(from: K.oven.from, to: K.milk.from, surface: .steel, left: .wall, right: .open),
                // The spilled milk.
                RaceScene.Section(from: K.milk.from, to: K.milk.to, surface: .milk, left: .wall, right: .open),
                RaceScene.Section(from: K.milk.to, to: K.oven.to, surface: .steel, left: .wall, right: .open),
                // The counter round the cat and home.
                RaceScene.Section(from: K.oven.to, to: K.spread.from, surface: .wood),
                // Where the carton's milk spreads once it tips.
                RaceScene.Section(from: K.spread.from, to: K.spread.to, surface: .wood,
                                  after: (event: K.carton, surface: .milk)),
            ],
            platforms: [
                // The glass turntable, as wide as the microwave, turning slowly: it carries you round with it.
                RaceScene.Platform(at: K.turntableMiddle, lateral: 0, halfLength: 118, halfWidth: 118, swing: 26,
                                   drift: 8, period: 210, phase: 0, look: Look.turntable),
            ],
            hazards: [
                // A hand reaching across for the cookies.
                RaceScene.Hazard(at: 0.085, halfLength: 22, halfWidth: 70, round: false, period: 165, offset: 0,
                                 warn: 42, active: 20, effect: .knock(250), look: Look.handCookie),
                // A hand setting a mug of cocoa down by the cat.
                RaceScene.Hazard(at: 0.685, lateral: -26, halfLength: 34, halfWidth: 34, period: 150, offset: 40,
                                 warn: 40, active: 24, effect: .spin, look: Look.handMug),
                RaceScene.Hazard(at: 0.725, lateral: 26, halfLength: 34, halfWidth: 34, period: 150, offset: 115,
                                 warn: 40, active: 24, effect: .spin, look: Look.handMug),
                // Once the carton tips: a tea towel wiping across the milk.
                RaceScene.Hazard(at: 0.900, halfLength: 26, halfWidth: 70, round: false, period: 160, offset: 30,
                                 warn: 40, active: 22, effect: .knock(-250), event: K.carton, look: Look.towel),
            ],
            events: [
                // The milk carton tips over on lap 2 or 3.
                RaceScene.Event(laps: 2...3, warn: 90),
            ])
    }()

    /// Where Kitchen Counter's parts are, for its art and tests.
    enum KitchenCounter {
        static let art = "midnight.counter"
        /// The warm worktop under the cabinet lights, the night-light's amber.
        static let theme: RaceTheme = {
            var t = MidnightSnackCup.theme
            t.road = RaceRGB(0.74, 0.55, 0.36)
            t.kerb = RaceRGB(0.95, 0.78, 0.45)
            return t
        }()
        /// The microwave's floor height, the way in and out, the turntable gap and the platform's middle.
        static let floor = 30.0
        static let microwaveIn = (from: 0.252, to: 0.284)
        static let turntable = (from: 0.296, to: 0.334)
        static let turntableMiddle = 0.315
        static let microwaveOut = (from: 0.345, to: 0.372)
        /// The oven's front (open on the right), the milk on it, and the spoon of the dash (its lip at the milk).
        static let oven = (from: 0.490, to: 0.574)
        static let milk = (from: 0.534, to: 0.568)
        static let dashRamp = 0.5293
        static let dashLateral = 44.0
        /// The oven clock (lap fraction, on the left: the oven's control panel beside the road).
        static let clock = (at: 0.552, lateral: -175.0)
        /// The night-light (lap fraction, lateral), and the cat, asleep on the inside of the hairpin.
        static let nightLight = (at: 0.040, lateral: -215.0)
        static let cat = 0.652
        /// Where the carton's milk spreads once it tips, and the event.
        static let spread = (from: 0.875, to: 0.925)
        static let carton = 0
        /// The cookie jar the road swerves round (on the inside of the swerve), and the butter past it.
        static let cookieJar = 0.165
        static let butter = 0.228
    }
}
