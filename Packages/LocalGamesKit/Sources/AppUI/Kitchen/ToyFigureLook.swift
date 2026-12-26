#if os(iOS)
import Foundation
import GameCore
import RealityKit
import RealtimeKit
import UIKit
import simd

/// The kitchen games' miniature toy person in RealityKit (docs/ART_DIRECTION.md section 9): the figure of
/// `ToyFigure` (RealtimeKit), one mesh on each joint (`ToyFigure.models`), the whole figure in one material, its
/// palette (`ToyFigurePalette`: team colour, deep, skin, rubber, cream, linen and the blue cuff, each with its own
/// roughness and clearcoat). Twelve draws a figure (the feet turn at the ankle); the chest and the head cast shadows. Built once per palette,
/// outfit and scale, then cloned: every clone shares the meshes and the material. Posed by turning its joint
/// entities (`ToyFigureRig.apply`); nothing is created, scaled or looked up per frame.
@MainActor
public enum ToyFigureLook {
    typealias Fig = ToyFigure

    private static var figures: [String: Entity] = [:]
    private static var meshes: [String: MeshResource] = [:]

    /// The joints, in the order `ToyFigureRig` finds them.
    public static let jointNames = ["chest", "head", "upperLeft", "foreLeft", "upperRight", "foreRight",
                                    "thighLeft", "shinLeft", "thighRight", "shinRight", "footLeft", "footRight"]

    /// A figure in `palette` and `outfit`, standing on y = 0 and facing +X, drawn at `scale` (the game's
    /// people-to-table scale: the figure is built in its own units, 6 to the cap). The returned entity holds one
    /// child named "body" (lean, bob and tip that; it carries `scale`), which holds the joints (`jointNames`; each
    /// a pivot at its joint, arms and legs hanging down its -Y), each holding its mesh. With a mitt, that forearm
    /// holds two: "mitt" (the forearm in the oven mitt, shown) and "bareForearm" (hidden), swapped by
    /// `ToyFigureRig.showMitt`.
    public static func figure(palette: ToyFigurePalette, outfit: ToyFigure.Outfit = .init(), scale: Float = 1) -> Entity {
        let dressed = outfitKey(outfit)
        let key = "toyFigure-\(palette.key)-\(dressed)-\(scale)-\(KitchenMaterial.quality.rawValue)"
        if let proto = figures[key] { return proto.clone(recursive: true) }
        let root = build(Fig.models(outfit), material: paint(palette), scale: scale, atlas: false) { model in
            "\(model.name)-\(dressed)"
        }
        figures[key] = root
        return root.clone(recursive: true)
    }

    /// The figure as the person `look` (`ToyFigure.models(_:person:)`): their head, hair, extras, build and height,
    /// their skin and hair colour and their painted face, in `palette`'s paint and deep (a team's kit, or their own
    /// shirt, `ToyFigurePalette.own`). The same entity layout as `figure(palette:outfit:scale:)`, twelve draws, one
    /// material with one small texture (`ToyFigureFace`). Meshes are shared by every figure with the same shape:
    /// the head by head, hair, extra, height and cap; the chest by build, height and band; the limbs by build.
    ///
    /// `cosmetics` fills the figure's cosmetic slots (a hat in the headwear slot, a held item in a hand;
    /// `ToyFigure.Cosmetics`), still twelve draws; none by default.
    public static func figure(palette: ToyFigurePalette, outfit: ToyFigure.Outfit = .init(), scale: Float = 1,
                              look: AvatarLook, cosmetics: ToyFigure.Cosmetics = .none) -> Entity {
        prototype(palette: palette, outfit: outfit, scale: scale, look: look, cosmetics: cosmetics)
            .clone(recursive: true)
    }

    /// The person figure's prototype (built and cached the first time), which `figure(...look:)` clones.
    private static func prototype(palette: ToyFigurePalette, outfit: ToyFigure.Outfit, scale: Float,
                                  look: AvatarLook, cosmetics: ToyFigure.Cosmetics) -> Entity {
        let key = personKey(palette: palette, outfit: outfit, scale: scale, look: look, cosmetics: cosmetics)
        if let proto = figures[key] { return proto }
        let person = ToyFigure.Person(look)
        let root = build(Fig.models(outfit, person: person, cosmetics: cosmetics),
                         material: ToyFigureFace.material(palette.person(look), look: look),
                         scale: scale, atlas: true) {
            personMeshKey($0, person: person, outfit: outfit, cosmetics: cosmetics)
        }
        figures[key] = root
        return root
    }

    private static func personKey(palette: ToyFigurePalette, outfit: ToyFigure.Outfit, scale: Float,
                                  look: AvatarLook, cosmetics: ToyFigure.Cosmetics) -> String {
        "toyPerson-\(palette.person(look).key)-\(ToyFigureFace.faceKey(look))-\(ToyFigure.Person(look).key)"
            + "-\(outfitKey(outfit))-\(scale)-\(KitchenMaterial.quality.rawValue)-\(ToyFigureFace.side)\(cosmetics.key)"
    }

    /// A person model's mesh in the cache: shared by every figure with the same shape (the head by head, hair and
    /// cut, extra, height, cap and hat; the chest by build, height, shape and band; the forearms by build, mitt,
    /// sleeves and held item; the other limbs by build).
    private static func personMeshKey(_ model: ToyFigure.Model, person: ToyFigure.Person, outfit: ToyFigure.Outfit,
                                      cosmetics: ToyFigure.Cosmetics) -> String {
        switch model.joint {
        case "head": return "person-head-\(person.headKey)-cap\(outfit.cap)-hat\(cosmetics.hat?.key ?? "")"
        case "chest":
            return "person-chest-b\(person.build)-t\(person.height)-p\(person.shape)-band\(outfit.band)"
        case "foreLeft", "foreRight":
            return "person-\(model.name)-b\(person.build)-u\(person.undershirt)-\(outfitKey(outfit))"
                + "-held\(cosmetics.held?.key ?? "")"
        default: return "person-\(model.name)-b\(person.build)-\(outfitKey(outfit))"
        }
    }

    /// One person figure a game will need: `figure(palette:outfit:scale:look:)`'s arguments.
    public struct Request: Sendable {
        public var palette: ToyFigurePalette
        public var outfit: ToyFigure.Outfit
        public var scale: Float
        public var look: AvatarLook
        public var cosmetics: ToyFigure.Cosmetics

        public init(palette: ToyFigurePalette, outfit: ToyFigure.Outfit, scale: Float, look: AvatarLook,
                    cosmetics: ToyFigure.Cosmetics = .none) {
            self.palette = palette
            self.outfit = outfit
            self.scale = scale
            self.look = look
            self.cosmetics = cosmetics
        }
    }

    /// Builds the figures a game is about to show before it shows them, so putting a team on the field (the
    /// first pitch, every change of sides) only clones: the meshes' triangles are worked out off the main thread,
    /// then each figure's texture, meshes and prototype are made on it one at a time, yielding between them so no
    /// frame waits on more than one. Figures already built are skipped.
    public static func prewarm(_ requests: [Request]) async {
        let todo = requests.filter {
            figures[personKey(palette: $0.palette, outfit: $0.outfit, scale: $0.scale, look: $0.look,
                              cosmetics: $0.cosmetics)] == nil
        }
        guard !todo.isEmpty else { return }
        // Every mesh not yet cached, keyed, then its triangles off the main thread.
        var models: [String: ToyFigure.Model] = [:]
        for r in todo {
            let person = ToyFigure.Person(r.look)
            for model in Fig.models(r.outfit, person: person, cosmetics: r.cosmetics) {
                let key = personMeshKey(model, person: person, outfit: r.outfit, cosmetics: r.cosmetics)
                if meshes[key] == nil { models[key] = model }
            }
        }
        let pending = models
        let worked = await Task.detached(priority: .userInitiated) {
            pending.mapValues { Fig.mesh($0, atlas: true) }
        }.value
        for (key, mesh) in worked where meshes[key] == nil {
            meshes[key] = meshResource(mesh)
            await Task.yield()
        }
        for r in todo {
            _ = prototype(palette: r.palette, outfit: r.outfit, scale: r.scale, look: r.look, cosmetics: r.cosmetics)
            await Task.yield()
        }
    }

    /// Builds a figure from `models` in `material`, each model's mesh cached under `meshKey`.
    private static func build(_ models: [ToyFigure.Model], material: any RealityKit.Material, scale: Float,
                              atlas: Bool, meshKey: (ToyFigure.Model) -> String) -> Entity {
        let root = Entity()
        root.name = "figure"
        let body = Entity()
        body.name = "body"
        body.scale = SIMD3(repeating: scale)
        root.addChild(body)
        var joints: [String: Entity] = [:]
        for name in jointNames {
            let e = Entity()
            e.name = name
            body.addChild(e)
            joints[name] = e
        }

        for model in models {
            let meshKey = meshKey(model)
            let mesh = meshes[meshKey] ?? meshResource(Fig.mesh(model, atlas: atlas))
            meshes[meshKey] = mesh
            let e = KitchenProps.model(mesh, material, name: model.name)
            e.components.set(DynamicLightShadowComponent(castsShadow: model.castsShadow))
            e.isEnabled = model.showing != .bare
            joints[model.joint]?.addChild(e)
        }

        ToyFigureRig(root).apply(Fig.standing)
        return root
    }

    /// Names an outfit in the caches (its meshes depend on nothing else).
    private static func outfitKey(_ outfit: ToyFigure.Outfit) -> String {
        let mitt = outfit.mitt.map { $0 == .left ? "L" : "R" } ?? "none"
        return "cap\(outfit.cap)-band\(outfit.band)-mitt\(mitt)"
    }

    /// The palette's material: each `ToyFigure.Swatch` cell in its colour, roughness and clearcoat. Falls back to
    /// the team's plain toy paint if the textures cannot be made.
    private static func paint(_ palette: ToyFigurePalette) -> any RealityKit.Material {
        guard let texture = KitchenTextures.palette(palette.key, colours: palette.colours) else {
            return KitchenMaterial.toyPaint(palette.paint)
        }
        return KitchenMaterial.palette(texture,
                                       roughness: KitchenTextures.paletteValues("toy-figure-rough",
                                                                                values: ToyFigurePalette.roughnessCells),
                                       clearcoat: KitchenTextures.paletteValues("toy-figure-coat",
                                                                                values: ToyFigurePalette.clearcoatCells),
                                       key: palette.key)
    }

    /// `mesh` as a RealityKit mesh (positions, normals, palette coordinates, triangles).
    public static func meshResource(_ mesh: ToyFigure.Mesh) -> MeshResource? {
        guard !mesh.positions.isEmpty, !mesh.indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(mesh.positions)
        descriptor.normals = MeshBuffers.Normals(mesh.normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(mesh.uvs)
        descriptor.primitives = .triangles(mesh.indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

/// One figure's joints, found once when the figure is placed, then turned every frame from a `ToyFigure.Pose`.
@MainActor
public struct ToyFigureRig {
    public let chest, head: Entity
    public let upperLeft, foreLeft, upperRight, foreRight: Entity
    public let thighLeft, shinLeft, thighRight, shinRight: Entity
    public let footLeft, footRight: Entity
    /// The mitt forearm in the oven mitt, and the same forearm bare (nil if the figure has none).
    public let mitt: Entity?
    public let bare: Entity?

    public init(_ figure: Entity) {
        func find(_ name: String) -> Entity { figure.findEntity(named: name) ?? Entity() }
        chest = find("chest")
        head = find("head")
        upperLeft = find("upperLeft")
        foreLeft = find("foreLeft")
        upperRight = find("upperRight")
        foreRight = find("foreRight")
        thighLeft = find("thighLeft")
        shinLeft = find("shinLeft")
        thighRight = find("thighRight")
        shinRight = find("shinRight")
        footLeft = find("footLeft")
        footRight = find("footRight")
        mitt = figure.findEntity(named: "mitt")
        bare = figure.findEntity(named: "bareForearm")
    }

    /// Turns every joint to `pose` (positions and rotations in the body's frame).
    public func apply(_ pose: ToyFigure.Pose) {
        Self.set(chest, pose.chest)
        Self.set(head, pose.head)
        Self.set(upperLeft, pose.upperLeft)
        Self.set(foreLeft, pose.foreLeft)
        Self.set(upperRight, pose.upperRight)
        Self.set(foreRight, pose.foreRight)
        Self.set(thighLeft, pose.thighLeft)
        Self.set(shinLeft, pose.shinLeft)
        Self.set(thighRight, pose.thighRight)
        Self.set(shinRight, pose.shinRight)
        Self.set(footLeft, pose.footLeft)
        Self.set(footRight, pose.footRight)
    }

    /// Shows or hides the mitt: the mitt forearm's mesh in the mitt, or the bare one (no-op without a mitt).
    public func showMitt(_ on: Bool) {
        if let mitt, mitt.isEnabled != on { mitt.isEnabled = on }
        if let bare, bare.isEnabled == on { bare.isEnabled = !on }
    }

    private static func set(_ entity: Entity, _ joint: ToyFigure.Joint) {
        let q = joint.rotation
        entity.position = joint.position
        entity.orientation = simd_quatf(ix: q.x, iy: q.y, iz: q.z, r: q.w)
    }
}

#endif
