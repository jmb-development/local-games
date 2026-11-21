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
    public static let scenes: [RaceScene] = [patioPicnic]

    /// What the 3D view draws for each of the cup's hazards and platforms (`RaceScene.Hazard.look`,
    /// `RaceScene.Platform.look`), read by `CookoutCupArt`.
    public enum Look {
        /// A ketchup bottle squeezed from above: a red puddle that holds you up.
        public static let ketchup = 1
        /// The same in mustard yellow.
        public static let mustard = 2
        /// A column of ants marching across the road with crumbs: run into it and you spin.
        public static let ants = 3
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
}
