#if os(iOS)
import RealityKit
import simd
import AppUI

/// A `BoardMap` as a RealityKit scene: its scenery, its spaces and the lines between them, and the golden spoon, shop and
/// thief beside them. Built once a match; the parts that move are kept so the match can move them.
@MainActor
struct MapStage {
    let root = Entity()
    let map: BoardMap
    let goldenSpoon: Entity
    private(set) var thief: Entity?
    /// The parts a map's trick and gate move: the sink's water and the tap's stream, the grill's lid, coals and flames.
    let water: Entity?, stream: Entity?
    let lid: Entity?, embers: Entity?, flames: Entity?

    init(_ map: BoardMap) {
        self.map = map
        root.name = "stage-\(map.id)"
        let scenery = Self.scenery(map)
        root.addChild(scenery)
        water = scenery.findEntity(named: "water")
        stream = scenery.findEntity(named: "stream")
        lid = scenery.findEntity(named: "lid")
        embers = scenery.findEntity(named: "embers")
        flames = scenery.findEntity(named: "flames")

        var pieces = KitchenBatch(), lines = KitchenBatch()
        for space in map.spaces {
            let p = SIMD3<Float>(space.position)
            SpacePieces.add(space.kind, at: p, seed: space.id, trick: map.trick, to: &pieces)
            for exit in space.exits where exit.step == .hop {
                SpacePieces.dots(from: p, to: SIMD3<Float>(map[exit.to].position), to: &lines)
            }
        }
        root.addChild(pieces.entity(name: "spaces", shadows: true))
        root.addChild(lines.entity(name: "lines"))

        goldenSpoon = MapProps.goldenSpoon()
        root.addChild(goldenSpoon)
        if let first = map.spoonStops.first { Self.stand(goldenSpoon, at: first) }
        for stop in map.shops {
            let stall = map.id == BoardMap.cookout.id ? MapProps.lemonadeStand() : MapProps.pantry()
            Self.stand(stall, at: stop)
            root.addChild(stall)
        }
        for stop in map.thieves {
            let animal = map.id == BoardMap.cookout.id ? MapProps.raccoon() : MapProps.mouse()
            Self.stand(animal, at: stop)
            root.addChild(animal)
            thief = animal
        }
    }

    private static func stand(_ e: Entity, at stop: BoardMap.Stop) {
        e.position = SIMD3<Float>(stop.position)
        e.orientation = simd_quatf(angle: Float(stop.yaw), axis: [0, 1, 0])
    }

    private static func scenery(_ map: BoardMap) -> Entity {
        switch map.id {
        case BoardMap.cookout.id: return CookoutScenery.build()
        default: return CounterScenery.build()
        }
    }
}
#endif
