import Foundation
import RealtimeKit

/// Every scene track, and where each one goes: the Dinner Cup's four take over the Breakfast Cup's classic slots
/// and the Cookout Cup's four the Tidy-Up Cup's, one slot at a time as each is finished (`slots`). A slot with no
/// scene yet keeps its classic circuit, so a cup always has four tracks.
///
/// Each cup's scenes live in that cup's own file (`DinnerCup.scenes`, `CookoutCup.scenes`) and its 3D art in
/// its own art file (`DinnerCupArt`, `CookoutCupArt`), so the two cups can be built side by side.
public enum RaceScenes {
    /// The classic slots each cup's scenes take, in story order.
    public static func slots(for cup: RaceScene.Cup) -> [Int] {
        switch cup {
        case .dinner: return [0, 10, 6, 5]
        case .cookout: return [3, 7, 11, 4]
        }
    }

    /// Which `RaceCups.all` cup each scene cup takes over.
    public static func cupIndex(for cup: RaceScene.Cup) -> Int {
        switch cup {
        case .dinner: return 0
        case .cookout: return 1
        }
    }

    /// Every finished scene.
    public static let all: [RaceScene] = DinnerCup.scenes + CookoutCup.scenes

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

    /// Keeps only the pads and boxes on solid, hazard-free road (none in a gap, on a platform run, or under a
    /// hazard's reach), so nothing waits where a kart can't get to it.
    static func keepReachable(_ spots: [RaceCircuit.Spot], scene: RaceSceneCourse) -> [RaceCircuit.Spot] {
        let lap = scene.lapLength
        func along(_ a: Double, _ b: Double) -> Double {
            var x = a - b
            if x > lap / 2 { x -= lap } else if x < -lap / 2 { x += lap }
            return x
        }
        // The scene's own set pieces (a ramp, a butter slick, a steak) keep their road to themselves.
        let pieces = scene.scene.pieces.map { (distance: ($0.at - floor($0.at)) * lap, lateral: $0.lateral) }
        return spots.filter { spot in
            guard !scene.isGap(atDistance: spot.distance) else { return false }
            guard !pieces.contains(where: { abs(along(spot.distance, $0.distance)) < 90 }) else { return false }
            let p = scene.track.pose(atDistance: spot.distance, lateralOffset: spot.lateral).position
            return !scene.traps.contains { t in
                var along = spot.distance - t.distance
                if along > scene.lapLength / 2 { along -= scene.lapLength } else if along < -scene.lapLength / 2 {
                    along += scene.lapLength
                }
                return scene.covers(t, p)
                    || abs(along) < t.hazard.halfLength + 40 && abs(spot.lateral - t.hazard.lateral) < t.hazard.halfWidth + 30
            }
        }
    }

    /// A cup's name, symbol and blurb once any of its scenes are in.
    static func cupLook(_ cup: RaceScene.Cup) -> (name: String, symbol: String, blurb: String) {
        switch cup {
        case .dinner: return ("Dinner Cup", "fork.knife.circle.fill", "From the shopping bags to the washing up")
        case .cookout: return ("Cookout Cup", "flame.fill", "Picnic table, grill, garden and dessert")
        }
    }

    /// True once at least one of `cup`'s scenes is in.
    static func hasScenes(_ cup: RaceScene.Cup) -> Bool { all.contains { $0.cup == cup } }
}
