import Foundation
import RealtimeKit

/// The Dinner Cup: one evening's dinner told in four races, in order: Setting Up (the shopping comes out of the
/// bags), Cooking (knife, spice jars, pans and the stove coming on), Dinner Table (round the plates while people
/// eat) and Cleanup (the dirty dishes, the sudsy sink and the drying rack). Each takes a Breakfast Cup slot
/// (`RaceScenes.slots`) as it is finished.
public enum DinnerCup {
    /// The finished scenes, in story order.
    public static let scenes: [RaceScene] = [settingUp]

    // MARK: Hazard and platform looks (what `DinnerCupArt` draws for each)

    enum Look {
        /// A giant hand setting a dinner plate down on the road.
        static let handWithPlate = 1
        /// A tin can rolling across the road from a tipped shopping bag.
        static let rollingCan = 2
        /// An orange rolling out of the bag (once the bag has tipped over).
        static let rollingOrange = 3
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
}
