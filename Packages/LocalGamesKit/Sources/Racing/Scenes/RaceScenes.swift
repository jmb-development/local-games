import Foundation
import RealtimeKit

/// Every scene track, and where each one goes: the Dinner Cup's four take over the Breakfast Cup's classic slots,
/// the Cookout Cup's four the Tidy-Up Cup's and the Midnight Snack Cup's four the classic Midnight Snack Cup's, one
/// slot at a time as each is finished (`slots`). A slot with no scene yet keeps its classic circuit, so a cup
/// always has four tracks.
///
/// Each cup's scenes live in that cup's own file (`DinnerCup.scenes`, `CookoutCup.scenes`,
/// `MidnightSnackCup.scenes`) and its 3D art in its own art file (`DinnerCupArt`, `CookoutCupArt`,
/// `MidnightSnackCupArt`), so the cups can be built side by side.
public enum RaceScenes {
    /// The classic slots each cup's scenes take, in story order.
    public static func slots(for cup: RaceScene.Cup) -> [Int] {
        switch cup {
        case .dinner: return [0, 10, 6, 5]
        case .cookout: return [3, 7, 11, 4]
        case .midnight: return [8, 9, 2, 1]
        // Slots of its own after the twelve classics (`RaceTracks.all` lists them after the classics).
        case .bakeSale: return [12, 13, 14, 15]
        }
    }

    /// Which cup (by id, `RaceCups.cup(_:)`) each scene cup is.
    public static func cupIndex(for cup: RaceScene.Cup) -> Int {
        switch cup {
        case .dinner: return 0
        case .cookout: return 1
        case .midnight: return 2
        case .bakeSale: return RaceCups.bakeSaleCupID
        }
    }

    /// Every finished scene.
    public static let all: [RaceScene] = DinnerCup.scenes + CookoutCup.scenes + MidnightSnackCup.scenes
        + BakeSaleCup.scenes

    /// The scenes by the classic slot they take.
    static let bySlot: [Int: RaceScene] = Dictionary(all.map { ($0.slot, $0) }, uniquingKeysWith: { a, _ in a })

    /// The scene in classic slot `slot`, if one has been built.
    public static func scene(slot: Int) -> RaceScene? { bySlot[slot] }

    /// The scene raced on circuit `circuit`, if it is one: looked up by its track id, and only when the circuit is
    /// this phone's own build of it (a host on another build sends a different road, raced as a plain circuit).
    public static func scene(for circuit: RaceCircuit) -> RaceScene? {
        guard case let .classic(index) = circuit.id else { return nil }
        let n = RaceTracks.count
        guard let scene = scene(slot: ((index % n) + n) % n) else { return nil }
        guard circuit.key == RaceCircuit.local(circuit.id).key else { return nil }
        return scene
    }

    /// The track info for a scene (as `RaceTracks.all` lists it).
    static func info(_ scene: RaceScene) -> RaceTrackInfo {
        RaceTrackInfo(id: .classic(scene.slot), name: scene.name, symbol: scene.symbol, theme: scene.theme,
                      track: scene.track)
    }

    /// `scene`'s set pieces on `track`, their lap fractions turned into distances.
    public static func features(_ scene: RaceScene, track: Track) -> [RaceFeature] {
        let lap = track.length
        return scene.pieces.map { p in
            let f = p.at - floor(p.at)
            return RaceFeature(p.kind, distance: f * lap, lateral: p.lateral)
        }
    }

    /// True when a pad or box at `distance`, `lateral` sits on solid, hazard-free road (not in a gap, on a platform
    /// run, beside one of the scene's own set pieces, or under a hazard's reach), so nothing waits where a kart
    /// can't get to it. `RaceCourse` keeps only these when it places a scene's pads and boxes.
    static func isReachable(distance: Double, lateral: Double, scene: RaceSceneCourse) -> Bool {
        let lap = scene.lapLength
        func along(_ a: Double, _ b: Double) -> Double {
            var x = a - b
            if x > lap / 2 { x -= lap } else if x < -lap / 2 { x += lap }
            return x
        }
        guard !scene.isGap(atDistance: distance) else { return false }
        // The scene's own set pieces (a ramp, a butter slick, a steak) keep their road to themselves.
        let pieces = scene.scene.pieces.map { ($0.at - floor($0.at)) * lap }
        guard !pieces.contains(where: { abs(along(distance, $0)) < 90 }) else { return false }
        let p = scene.track.pose(atDistance: distance, lateralOffset: lateral).position
        return !scene.traps.contains { t in
            scene.covers(t, p)
                || abs(along(distance, t.distance)) < t.hazard.halfLength + 40
                && abs(lateral - t.hazard.lateral) < t.hazard.halfWidth + 30
        }
    }

    /// A cup's name, symbol and blurb once any of its scenes are in.
    static func cupLook(_ cup: RaceScene.Cup) -> (name: String, symbol: String, blurb: String) {
        switch cup {
        case .dinner: return ("Dinner Cup", "fork.knife.circle.fill", "From the shopping bags to the washing up")
        case .cookout: return ("Cookout Cup", "flame.fill", "Picnic table, grill, garden and dessert")
        case .midnight: return ("Midnight Snack Cup", "moon.stars.fill", "Fridge, freezer, pantry and the counter by night")
        case .bakeSale: return ("Bake Sale Cup", "birthday.cake.fill", "Flour, dough, icing and the sale table")
        }
    }

    /// True once at least one of `cup`'s scenes is in.
    static func hasScenes(_ cup: RaceScene.Cup) -> Bool { all.contains { $0.cup == cup } }
}
