import Foundation
import RealtimeKit

/// The Dinner Cup: one evening's dinner told in four races, in order: Setting Up (the shopping comes out of the
/// bags), Cooking (knife, spice jars, pans and the stove coming on), Dinner Table (round the plates while people
/// eat) and Cleanup (the dirty dishes, the sudsy sink and the drying rack). Each takes a Breakfast Cup slot
/// (`RaceScenes.slots`) as it is finished.
public enum DinnerCup {
    /// The finished scenes, in story order.
    public static let scenes: [RaceScene] = []
}
