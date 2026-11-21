import Foundation
import RealtimeKit

/// The Dinner Cup: one evening's dinner told in four races, in order: Setting Up (the shopping comes out of the
/// bags), Cooking (knife, spice jars, pans and the stove coming on), Dinner Table (round the plates while people
/// eat) and Cleanup (the dirty dishes, the sudsy sink and the drying rack). Each takes a Breakfast Cup slot
/// (`RaceScenes.slots`) as it is finished.
public enum DinnerCup {
    /// The finished scenes, in story order.
    public static let scenes: [RaceScene] = [settingUp, cooking, dinnerTable, cleanup]

    // MARK: Hazard and platform looks (what `DinnerCupArt` draws for each)

    enum Look {
        /// A giant hand setting a dinner plate down on the road.
        static let handWithPlate = 1
        /// A tin can rolling across the road from a tipped shopping bag.
        static let rollingCan = 2
        /// An orange rolling out of the bag (once the bag has tipped over).
        static let rollingOrange = 3
        /// A giant hand chopping carrots with a chef's knife, the blade coming down across the road.
        static let knife = 4
        /// A hand shaking a jar of chilli flakes over the road.
        static let shaker = 5
        /// A spatula sweeping across the frying pan.
        static let spatula = 6
        /// A gas flame licking up the pan's side (once the stove is on).
        static let flame = 7
        /// Hot oil spitting in the pan (once the stove is on).
        static let oil = 8
        /// A diner's fork stabbing down at their dinner.
        static let fork = 9
        /// The gravy boat being passed round, pouring a stream of gravy across the road.
        static let gravyPour = 10
        /// An arm reaching across the table for the salt, sweeping across the road.
        static let reachingHand = 11
        /// A dirty plate rolling on its edge off a teetering stack.
        static let rollingPlate = 12
        /// A hand scraping leftovers off a plate, sweeping across the road.
        static let scraper = 13
        /// A hand slotting a clean plate into the drying rack.
        static let rackHand = 14
        /// The tap on full: a jet of water across the road (once it's been turned on).
        static let tapJet = 15
        /// A tea towel wiping along the counter.
        static let wiper = 16
        /// Things floating in the sink to drive across: a plate, a sponge, a baking tray.
        static let floatingPlate = 17
        static let floatingSponge = 18
        static let floatingTray = 19
    }

    // MARK: 1. Setting Up

    /// The shopping has just come home. Out of the start on the worktop, through the tunnel of a paper grocery
    /// bag, up the chopping board where a hand is setting the plates out, past the cans rolling out of a bag
    /// toward the counter's open edge, a jump from the bread bin down onto the tea towel, and back along the
    /// counter. On lap 2 or 3 the second bag tips over: oranges roll across the bag tunnel's exit and a can rolls
    /// across the home straight.
    static let settingUp = RaceScene(
        cup: .dinner, order: 0, name: "Setting Up", symbol: "bag.fill", theme: settingUpTheme,
        track: RaceScene.filleted([Vec2(-1050, -480), Vec2(650, -480), Vec2(1050, -150), Vec2(1050, 480),
                                   Vec2(150, 480), Vec2(-150, 180), Vec2(-500, 480), Vec2(-1050, 480)],
                                  radii: [300, 260, 260, 300, 200, 180, 200, 300], start: 0.3),
        art: "dinner.settingUp",
        // Three spoon ramps side by side across the bread bin's lid, so the whole road takes off over the gap. They
        // sit far enough up the straight that even a boosted flight lands before the bend.
        pieces: [RaceScene.Piece(.ramp, at: 0.471, lateral: -44), RaceScene.Piece(.ramp, at: 0.471),
                 RaceScene.Piece(.ramp, at: 0.471, lateral: 44), RaceScene.Piece(.butter, at: 0.88, lateral: 30)],
        levels: [RaceScene.Level(at: 0.0, height: 0), RaceScene.Level(at: 0.21, height: 0),
                 RaceScene.Level(at: 0.29, height: 45), RaceScene.Level(at: 0.475, height: 45),
                 RaceScene.Level(at: 0.49, height: 15), RaceScene.Level(at: 0.76, height: 15),
                 RaceScene.Level(at: 0.84, height: 0)],
        sections: [
            // The worktop out of the start.
            RaceScene.Section(from: 0.0, to: 0.08, surface: .wood),
            // Through the paper grocery bag (walls: its sides).
            RaceScene.Section(from: 0.08, to: 0.2, surface: .paper),
            RaceScene.Section(from: 0.2, to: 0.29, surface: .wood),
            // Up on the chopping board: open on the left where the board ends.
            RaceScene.Section(from: 0.29, to: 0.4, surface: .board, left: .open),
            // Can alley along the counter's open edge (right).
            RaceScene.Section(from: 0.4, to: 0.4755, surface: .wood, right: .open),
            // Off the bread bin: a jump down to the tea towel, starting right at the ramps' lips (about 50 units:
            // any kart going faster than a crawl clears it).
            .gap(from: 0.4755, to: 0.4845, surface: .wood),
            // The tea towel, open on the left (it hangs over the counter's edge).
            RaceScene.Section(from: 0.4845, to: 0.7, surface: .cloth, left: .open),
            RaceScene.Section(from: 0.7, to: 1.0, surface: .wood),
        ],
        hazards: [
            // A hand setting a plate down on the chopping board, a little left of the middle.
            RaceScene.Hazard(at: 0.34, lateral: -22, halfLength: 42, halfWidth: 42, period: 165, offset: 0, warn: 36,
                             active: 24, effect: .spin, look: Look.handWithPlate),
            // Cans rolling out of the bag toward the open edge (a shove right).
            RaceScene.Hazard(at: 0.42, halfLength: 18, halfWidth: 70, round: false, period: 120, offset: 40, warn: 33,
                             active: 14, effect: .knock(300), look: Look.rollingCan),
            RaceScene.Hazard(at: 0.452, halfLength: 18, halfWidth: 70, round: false, period: 120, offset: 100, warn: 33,
                             active: 14, effect: .knock(300), look: Look.rollingCan),
            // The second place setting, on the tea towel's far side.
            RaceScene.Hazard(at: 0.64, lateral: 24, halfLength: 42, halfWidth: 42, period: 150, offset: 70, warn: 36,
                             active: 24, effect: .spin, look: Look.handWithPlate),
            // Once the second bag tips: oranges across the bag tunnel's exit, a can across the home straight.
            RaceScene.Hazard(at: 0.205, halfLength: 22, halfWidth: 70, round: false, period: 105, offset: 0, warn: 33,
                             active: 14, effect: .knock(-260), event: 0, look: Look.rollingOrange),
            RaceScene.Hazard(at: 0.93, halfLength: 18, halfWidth: 70, round: false, period: 135, offset: 60, warn: 33,
                             active: 14, effect: .knock(-300), event: 0, look: Look.rollingCan),
        ],
        events: [RaceScene.Event(laps: 2...3, warn: 90)])

    /// Warm kitchen evening light: a honey worktop, cream walls.
    static let settingUpTheme = RaceTheme(
        road: RaceRGB(0.72, 0.52, 0.32), kerb: RaceRGB(0.86, 0.32, 0.24), ground: RaceRGB(0.93, 0.89, 0.8),
        groundAlt: RaceRGB(0.86, 0.8, 0.7), barrier: RaceRGB(0.78, 0.6, 0.42), prop: RaceRGB(0.97, 0.95, 0.9),
        propAlt: RaceRGB(0.86, 0.32, 0.24), sky: RaceRGB(1, 0.88, 0.7), pattern: .tiles, props: .cups)

    // MARK: 2. Cooking

    /// Dinner on the go. Off the chopping board where a knife is chopping carrots, through a chicane between the
    /// spice jars, up over the rim of the big frying pan on the stove and right round inside it (a spatula sweeping
    /// it), out up the pan's handle where it rests on an upturned mixing bowl, round the bowl's top, and down a
    /// wooden spoon to the counter. On lap 2 or 3 the stove clicks on: flames lick up round the pan, the oil spits,
    /// and the pan goes slick.
    static let cooking = RaceScene(
        cup: .dinner, order: 1, name: "Cooking", symbol: "frying.pan.fill", theme: cookingTheme,
        track: RaceScene.filleted([Vec2(-1010, -520), Vec2(400, -520), Vec2(400, -250), Vec2(660, -90),
                                   Vec2(660, 90), Vec2(400, 250), Vec2(400, 1050), Vec2(-1010, 1050)],
                                  radii: [260, 170, 150, 150, 150, 150, 290, 240], start: 0.33),
        art: "dinner.cooking",
        // A knob of butter melting in the pan, and a meatball that rolled off the board onto the counter.
        pieces: [RaceScene.Piece(.butter, at: 0.4, lateral: -35), RaceScene.Piece(.meatball, at: 0.86, lateral: -30)],
        levels: [RaceScene.Level(at: 0.0, height: 25), RaceScene.Level(at: 0.125, height: 25),
                 RaceScene.Level(at: 0.15, height: 0), RaceScene.Level(at: 0.32, height: 0),
                 // Up the outside of the pan and over its rim (held above the lip while either edge of the road is
                 // still crossing it), down onto its floor once the whole road is inside; out again the same way.
                 RaceScene.Level(at: 0.343, height: 88), RaceScene.Level(at: 0.368, height: 88),
                 RaceScene.Level(at: 0.386, height: 30), RaceScene.Level(at: 0.516, height: 30),
                 RaceScene.Level(at: 0.534, height: 88), RaceScene.Level(at: 0.559, height: 88),
                 // Up the handle onto the upturned bowl, and down the wooden spoon once it is clear of the bowl.
                 RaceScene.Level(at: 0.6, height: 110), RaceScene.Level(at: 0.755, height: 110),
                 RaceScene.Level(at: 0.81, height: 0), RaceScene.Level(at: 0.945, height: 0),
                 RaceScene.Level(at: 0.97, height: 25)],
        sections: [
            // The chopping board, across the start.
            RaceScene.Section(from: 0.97, to: 0.125, surface: .board),
            // Down onto the counter and through the spice jars.
            RaceScene.Section(from: 0.125, to: 0.32, surface: .wood),
            // Up the outside of the frying pan and over its rim: a bridge, open both sides.
            RaceScene.Section(from: 0.32, to: 0.388, surface: .steel, left: .open, right: .open,
                              after: (event: 0, surface: hotPan)),
            // Round inside the pan (its side is the wall), slick with hot oil once the stove is on.
            RaceScene.Section(from: 0.388, to: 0.516, surface: .steel, after: (event: 0, surface: hotPan)),
            // Back up over the rim.
            RaceScene.Section(from: 0.516, to: 0.559, surface: .steel, left: .open, right: .open,
                              after: (event: 0, surface: hotPan)),
            // The pan's handle, the upturned bowl's top and the wooden spoon: in the air, open both sides.
            .ledge(from: 0.559, to: 0.618, surface: .plastic, thickness: 14),
            .ledge(from: 0.618, to: 0.755, surface: .ceramic, thickness: 45),
            .ledge(from: 0.755, to: 0.81, surface: .wood, thickness: 14),
            RaceScene.Section(from: 0.81, to: 0.97, surface: .wood),
        ],
        hazards: [
            // The knife chopping carrots, on the left of the board and then the right.
            RaceScene.Hazard(at: 0.05, lateral: -24, halfLength: 14, halfWidth: 46, round: false, period: 120,
                             offset: 0, warn: 33, active: 12, effect: .spin, look: Look.knife),
            RaceScene.Hazard(at: 0.11, lateral: 24, halfLength: 14, halfWidth: 46, round: false, period: 120,
                             offset: 60, warn: 33, active: 12, effect: .spin, look: Look.knife),
            // A hand shaking chilli flakes over the middle of the chicane.
            RaceScene.Hazard(at: 0.255, halfLength: 34, halfWidth: 34, period: 150, offset: 20, warn: 36, active: 20,
                             effect: .spin, look: Look.shaker),
            // A spatula sweeping across the pan, shoving karts in toward the onions in the middle.
            RaceScene.Hazard(at: 0.417, halfLength: 18, halfWidth: 70, round: false, period: 135, offset: 0, warn: 36,
                             active: 14, effect: .knock(280), look: Look.spatula),
            RaceScene.Hazard(at: 0.496, halfLength: 18, halfWidth: 70, round: false, period: 135, offset: 70,
                             warn: 36, active: 14, effect: .knock(280), look: Look.spatula),
            // Once the stove is on: flames licking up the pan's side (a hop), and the oil spitting.
            RaceScene.Hazard(at: 0.343, lateral: -38, halfLength: 30, halfWidth: 30, period: 90, offset: 0, warn: 33,
                             active: 14, effect: .toss(16), event: 0, look: Look.flame),
            RaceScene.Hazard(at: 0.343, lateral: 38, halfLength: 30, halfWidth: 30, period: 90, offset: 45, warn: 33,
                             active: 14, effect: .toss(16), event: 0, look: Look.flame),
            RaceScene.Hazard(at: 0.389, lateral: 25, halfLength: 28, halfWidth: 28, period: 105, offset: 20, warn: 33,
                             active: 14, effect: .spin, event: 0, look: Look.oil),
            RaceScene.Hazard(at: 0.462, lateral: -25, halfLength: 28, halfWidth: 28, period: 105, offset: 70, warn: 33,
                             active: 14, effect: .spin, event: 0, look: Look.oil),
        ],
        events: [RaceScene.Event(laps: 2...3, warn: 90)])

    /// The pan once the stove is on: hot oil, slick underfoot.
    static let hotPan = RaceScene.Surface(.steel, grip: 0.72)

    /// The stove's warm light: brushed steel, copper.
    static let cookingTheme = RaceTheme(
        road: RaceRGB(0.62, 0.45, 0.3), kerb: RaceRGB(0.85, 0.45, 0.2), ground: RaceRGB(0.9, 0.87, 0.8),
        groundAlt: RaceRGB(0.8, 0.76, 0.68), barrier: RaceRGB(0.55, 0.57, 0.6), prop: RaceRGB(0.94, 0.92, 0.88),
        propAlt: RaceRGB(0.85, 0.45, 0.2), sky: RaceRGB(1, 0.84, 0.66), pattern: .tiles, props: .cups)

    // MARK: 3. Dinner Table

    /// Dinner is served. Round the edge of the table between the place settings, where forks keep stabbing down at
    /// dinner, past the gravy boat being passed round, right round the carving board with the roast chicken
    /// on it, along the far side where hands reach over for the salt, and a jump off a folded napkin clean over
    /// the bread basket. On lap 2 or 3 seconds go round: the gravy boat pours again and the cloth by it is a slow
    /// gravy puddle from then on.
    static let dinnerTable = RaceScene(
        cup: .dinner, order: 2, name: "Dinner Table", symbol: "fork.knife.circle.fill", theme: dinnerTableTheme,
        track: RaceScene.filleted([Vec2(-1000, -500), Vec2(800, -500), Vec2(800, 250), Vec2(250, 250),
                                   Vec2(250, 900), Vec2(-1000, 900)],
                                  radii: [260, 260, 220, 200, 280, 260], start: 0.3),
        art: "dinner.table",
        // A slab of roast on the carving board, and three napkin ramps across the road before the bread basket.
        pieces: [RaceScene.Piece(.steak, at: 0.5, lateral: 32),
                 RaceScene.Piece(.ramp, at: DinnerTable.rampAt, lateral: -44), RaceScene.Piece(.ramp, at: DinnerTable.rampAt),
                 RaceScene.Piece(.ramp, at: DinnerTable.rampAt, lateral: 44)],
        levels: [RaceScene.Level(at: 0.0, height: 0),
                 // Up the carving board's bevelled edge, round its top and down off it again.
                 RaceScene.Level(at: 0.395, height: 0), RaceScene.Level(at: 0.408, height: 20),
                 RaceScene.Level(at: 0.597, height: 20), RaceScene.Level(at: 0.612, height: 0),
                 // Up the folded napkins to the jump, down onto the placemat beyond the bread basket.
                 RaceScene.Level(at: 0.735, height: 0), RaceScene.Level(at: 0.765, height: 35),
                 RaceScene.Level(at: DinnerTable.gap.from, height: 35),
                 RaceScene.Level(at: DinnerTable.gap.to, height: 10), RaceScene.Level(at: 0.84, height: 10),
                 RaceScene.Level(at: 0.86, height: 0)],
        sections: [
            RaceScene.Section(from: 0.0, to: 0.24, surface: .cloth),
            // By the gravy boat: gravy everywhere once seconds have gone round.
            RaceScene.Section(from: 0.24, to: 0.32, surface: .cloth, after: (event: 0, surface: .gravy)),
            RaceScene.Section(from: 0.32, to: 0.408, surface: .cloth),
            // The round carving board in the middle of the table, open all round.
            .ledge(from: 0.408, to: 0.597, surface: .board, thickness: 20),
            RaceScene.Section(from: 0.597, to: 0.735, surface: .cloth),
            // The folded napkins up to the jump, open both sides.
            .ledge(from: 0.735, to: DinnerTable.gap.from, surface: .paper, thickness: 35),
            .gap(from: DinnerTable.gap.from, to: DinnerTable.gap.to, surface: .cloth),
            // The placemat on the far side.
            .ledge(from: DinnerTable.gap.to, to: 0.84, surface: .board, thickness: 10),
            RaceScene.Section(from: 0.84, to: 1.0, surface: .cloth),
        ],
        hazards: [
            // Forks stabbing down at someone's dinner, from the left place setting and then the right.
            RaceScene.Hazard(at: 0.06, lateral: -28, halfLength: 22, halfWidth: 30, period: 130, offset: 0, warn: 33,
                             active: 14, effect: .spin, look: Look.fork),
            RaceScene.Hazard(at: 0.12, lateral: 28, halfLength: 22, halfWidth: 30, period: 130, offset: 65, warn: 33,
                             active: 14, effect: .spin, look: Look.fork),
            // The gravy boat being passed: a pour across the road that bogs you down.
            RaceScene.Hazard(at: 0.28, halfLength: 34, halfWidth: 60, round: false, period: 180, offset: 30, warn: 40,
                             active: 30, effect: .slow, look: Look.gravyPour),
            // A carving fork on the board.
            RaceScene.Hazard(at: 0.46, lateral: -26, halfLength: 22, halfWidth: 30, period: 140, offset: 40, warn: 33,
                             active: 14, effect: .spin, look: Look.fork),
            // Hands reaching across for the salt and pepper, sweeping karts aside.
            RaceScene.Hazard(at: 0.62, halfLength: 22, halfWidth: 70, round: false, period: 150, offset: 0, warn: 36,
                             active: 16, effect: .knock(-260), look: Look.reachingHand),
            RaceScene.Hazard(at: 0.68, halfLength: 22, halfWidth: 70, round: false, period: 150, offset: 75, warn: 36,
                             active: 16, effect: .knock(260), look: Look.reachingHand),
            // Seconds: the gravy comes round again and pours twice as long.
            RaceScene.Hazard(at: 0.26, lateral: 20, halfLength: 34, halfWidth: 50, round: false, period: 150,
                             offset: 100, warn: 40, active: 40, effect: .slow, event: 0, look: Look.gravyPour),
        ],
        events: [RaceScene.Event(laps: 2...3, warn: 90)])

    /// Where the Dinner Table's jump is: the gap over the bread basket, and the napkin ramps whose lips meet it.
    enum DinnerTable {
        static let gap = (from: 0.78, to: 0.796)
        static let rampAt = 0.7752
    }

    /// Candlelight on a white cloth: warm cream, burgundy napkins.
    static let dinnerTableTheme = RaceTheme(
        road: RaceRGB(0.95, 0.93, 0.88), kerb: RaceRGB(0.84, 0.34, 0.38), ground: RaceRGB(0.93, 0.9, 0.84),
        groundAlt: RaceRGB(0.86, 0.82, 0.75), barrier: RaceRGB(0.6, 0.42, 0.28), prop: RaceRGB(0.97, 0.95, 0.9),
        propAlt: RaceRGB(0.55, 0.16, 0.2), sky: RaceRGB(1, 0.86, 0.68), pattern: .tiles, props: .cups)

    // MARK: 4. Cleanup

    /// After dinner. Along the dish counter between the stacks of dirty plates (one rolls off now and then, and a
    /// hand scrapes the leftovers off another), down the draining board, across the sudsy sink on the plates,
    /// sponge and baking tray floating in it (or a risky jump from the spoon on the outside lane, clean over the
    /// first of them), past the tap, through the drying rack where clean plates are slotted in, and home along the
    /// tea towel being used to dry up. On lap 2 or 3 someone turns the tap on full: a jet of water across the road
    /// by the tap, and the draining board is slick with it.
    static let cleanup = RaceScene(
        cup: .dinner, order: 3, name: "Cleanup", symbol: "bubbles.and.sparkles.fill", theme: cleanupTheme,
        track: RaceScene.filleted([Vec2(-1000, -450), Vec2(800, -450), Vec2(800, 950), Vec2(-1000, 950)],
                                  radii: [260, 260, 260, 260], start: 0.3),
        art: "dinner.cleanup",
        // The risky jump: a ladle's handle as a ramp on the outside lane, its lip at the sink's edge; and a sponge
        // left on the counter.
        pieces: [RaceScene.Piece(.ramp, at: Cleanup.rampAt, lateral: -44),
                 RaceScene.Piece(.butter, at: 0.93, lateral: 26)],
        levels: [RaceScene.Level(at: 0.0, height: 30), RaceScene.Level(at: Cleanup.sink.from, height: 30),
                 // The suds lie lower than the counter; the floating things ride on them.
                 RaceScene.Level(at: Cleanup.sink.from + 0.004, height: 12),
                 RaceScene.Level(at: Cleanup.sink.to - 0.004, height: 12),
                 RaceScene.Level(at: Cleanup.sink.to, height: 30)],
        sections: [
            // The dish counter.
            RaceScene.Section(from: 0.97, to: 0.2, surface: .wood),
            // The draining board down to the sink, wet once the tap's been on full.
            RaceScene.Section(from: 0.2, to: Cleanup.sink.from, surface: .steel, after: (event: 0, surface: wetSteel)),
            // The sink: nothing but suds and what floats on them.
            .gap(from: Cleanup.sink.from, to: Cleanup.sink.to, surface: .suds),
            // Past the tap, on the sink's far edge.
            RaceScene.Section(from: Cleanup.sink.to, to: 0.42, surface: .steel, after: (event: 0, surface: wetSteel)),
            // Through the drying rack.
            RaceScene.Section(from: 0.42, to: 0.7, surface: .plastic),
            // The tea towel laid along the counter.
            RaceScene.Section(from: 0.7, to: 0.97, surface: .cloth),
        ],
        // Five things afloat, end to end across the suds and tucked under the sink's rim at each end, so a kart
        // that keeps to them never touches the water; they bob and drift, so the line across shifts every lap.
        platforms: [
            RaceScene.Platform(at: 0.2769, lateral: 8, halfLength: 56, halfWidth: 56, swing: 14, drift: 5,
                               period: 210, phase: 0, look: Look.floatingPlate),
            RaceScene.Platform(at: 0.2915, lateral: -8, halfLength: 56, halfWidth: 52, swing: 18, drift: 5,
                               period: 240, phase: 0.4, look: Look.floatingSponge),
            RaceScene.Platform(at: 0.3061, lateral: 0, halfLength: 56, halfWidth: 60, swing: 10, drift: 5,
                               period: 270, phase: 0.7, look: Look.floatingTray),
            RaceScene.Platform(at: 0.3207, lateral: 10, halfLength: 56, halfWidth: 56, swing: 16, drift: 5,
                               period: 225, phase: 0.2, look: Look.floatingPlate),
            RaceScene.Platform(at: 0.3354, lateral: -6, halfLength: 56, halfWidth: 52, swing: 14, drift: 5,
                               period: 250, phase: 0.55, look: Look.floatingSponge),
        ],
        hazards: [
            // A plate rolling off a teetering stack, across the counter.
            RaceScene.Hazard(at: 0.07, halfLength: 12, halfWidth: 60, round: false, period: 150, offset: 0, warn: 36,
                             active: 14, effect: .knock(-280), look: Look.rollingPlate),
            // A hand scraping leftovers off a plate: a shove from the other side.
            RaceScene.Hazard(at: 0.135, halfLength: 22, halfWidth: 70, round: false, period: 150, offset: 70,
                             warn: 36, active: 16, effect: .knock(260), look: Look.scraper),
            // Clean plates being slotted into the rack, from either side.
            RaceScene.Hazard(at: 0.5, lateral: -30, halfLength: 12, halfWidth: 34, period: 135, offset: 0, warn: 33,
                             active: 14, effect: .spin, look: Look.rackHand),
            RaceScene.Hazard(at: 0.56, lateral: 30, halfLength: 12, halfWidth: 34, period: 135, offset: 65, warn: 33,
                             active: 14, effect: .spin, look: Look.rackHand),
            RaceScene.Hazard(at: 0.62, lateral: -30, halfLength: 12, halfWidth: 34, period: 135, offset: 30,
                             warn: 33, active: 14, effect: .spin, look: Look.rackHand),
            // The tea towel wiping along the counter, sweeping karts aside.
            RaceScene.Hazard(at: 0.8, halfLength: 26, halfWidth: 70, round: false, period: 160, offset: 40, warn: 36,
                             active: 18, effect: .knock(-260), look: Look.wiper),
            // The tap on full: a jet of water across the road by the tap.
            RaceScene.Hazard(at: 0.37, halfLength: 26, halfWidth: 70, round: false, period: 120, offset: 0, warn: 40,
                             active: 20, effect: .knock(-300), event: 0, look: Look.tapJet),
        ],
        events: [RaceScene.Event(laps: 2...3, warn: 90)])

    /// Where Cleanup's sink is, and the ladle ramp whose lip meets its edge.
    enum Cleanup {
        static let sink = (from: 0.27, to: 0.342)
        static let rampAt = 0.2656
    }

    /// The draining board once the tap's been on full.
    static let wetSteel = RaceScene.Surface(.steel, grip: 0.78)

    /// Bright washing-up: white tiles, sink steel, sponge yellow, suds blue.
    static let cleanupTheme = RaceTheme(
        road: RaceRGB(0.86, 0.88, 0.9), kerb: RaceRGB(0.95, 0.72, 0.2), ground: RaceRGB(0.9, 0.93, 0.95),
        groundAlt: RaceRGB(0.8, 0.86, 0.9), barrier: RaceRGB(0.4, 0.62, 0.82), prop: RaceRGB(0.97, 0.97, 0.98),
        propAlt: RaceRGB(0.4, 0.62, 0.82), sky: RaceRGB(0.86, 0.92, 1), pattern: .tiles, props: .cups)
}
