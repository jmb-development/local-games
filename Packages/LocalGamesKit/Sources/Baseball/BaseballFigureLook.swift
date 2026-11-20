#if os(iOS)
import RealityKit
import UIKit
import AppUI

/// Spoon Ball's players in RealityKit: the toy person of `SpoonBallFigure`, built from rounded boxes and balls in
/// the kit's materials (team toy paint, deep-coloured legs and brim, skin, rubber shoes and dot eyes, a linen
/// oven mitt with a blue cuff). Built once per team and glove hand, then cloned: every clone shares the meshes
/// and materials. Posed by turning its joint entities (`SpoonBallFigureRig.apply`); nothing is created, scaled or
/// looked up per frame.
extension SpoonBallLook {
    typealias Fig = SpoonBallFigure

    private static var figures: [String: Entity] = [:]

    /// A team's figure standing on y = 0 and facing +X, the oven mitt on `glove`'s hand. The returned entity holds
    /// one child named "body" (lean, bob and tip that), which holds the joints: "chest", "head", "upperLeft",
    /// "foreLeft", "upperRight", "foreRight", "thighLeft", "shinLeft", "thighRight", "shinRight" (each a pivot
    /// at its joint; arms and legs hang down its -Y), and the mitt ("mitt") under the glove forearm.
    static func figure(team: Int, glove: SpoonBallFigure.Side) -> Entity {
        let t = min(max(team, 0), 1)
        let key = "figure-\(t)-\(glove == .left ? "L" : "R")-\(KitchenMaterial.quality.rawValue)-\(GraphicsSettings.tier.rawValue)"
        if let proto = figures[key] { return proto.clone(recursive: true) }
        let style = TeamColor.spoonBall[t]
        let root = Entity()
        root.name = "figure"
        let body = Entity()
        body.name = "body"
        root.addChild(body)

        let paint = KitchenMaterial.toyPaint(style.bright)
        let deep = KitchenMaterial.toyPaintDeep(style.deep)
        let skin = KitchenMaterial.toyPaint(KitchenPalette.skin)
        let shoe = KitchenMaterial.rubber
        let eye = KitchenMaterial.unlit(KitchenPalette.rubber)
        let ball = MeshResource.generateSphere(radius: 1)

        func joint(_ name: String) -> Entity {
            let e = Entity()
            e.name = name
            body.addChild(e)
            return e
        }
        func part(_ mesh: MeshResource, _ material: any RealityKit.Material, _ name: String, in parent: Entity,
                  at position: SIMD3<Float>, scale: SIMD3<Float> = [1, 1, 1]) {
            let e = KitchenProps.model(mesh, material, name: name)
            e.position = position
            e.scale = scale
            parent.addChild(e)
        }
        /// A rounded rod `length` long between its rounded ends' middles, hanging down -Y from its joint.
        func rod(length: Float, radius: Float) -> MeshResource {
            .generateBox(width: 2 * radius, height: length + 2 * radius, depth: 2 * radius, cornerRadius: radius * 0.96)
        }

        // Chest: the torso (and the Basils' cream band) standing up from the hips.
        let chest = joint("chest")
        let torsoHeight = Fig.torsoTop - Fig.torsoBottom
        part(.generateBox(width: Fig.torsoDepth, height: torsoHeight, depth: Fig.torsoWidth, cornerRadius: 0.42), paint,
             "torso", in: chest, at: [0, (Fig.torsoTop + Fig.torsoBottom) / 2, 0])
        if style.hasCreamBand {
            part(.generateBox(width: Fig.torsoDepth + 0.08, height: Fig.bandHeight, depth: Fig.torsoWidth + 0.08,
                              cornerRadius: Fig.bandCorner),
                 KitchenMaterial.toyPaint(KitchenPalette.ceramic), "band", in: chest, at: [0, Fig.bandMiddle, 0])
        }

        // Head: skin, two dot eyes, the team cap's crown and its deep brim pointing the way it looks.
        let head = joint("head")
        part(ball, skin, "face", in: head, at: [0, Fig.headUp, 0], scale: SIMD3(repeating: Fig.headRadius))
        for side in [-1, 1] as [Float] {
            part(ball, eye, "eye", in: head, at: [Fig.eye.x, Fig.headUp + Fig.eye.y, side * Fig.eye.z],
                 scale: SIMD3(repeating: Fig.eyeRadius))
        }
        part(ball, paint, "crown", in: head, at: [0, Fig.headUp + Fig.crownLift, 0], scale: Fig.crownHalf)
        let brim = KitchenProps.model(.generateBox(width: Fig.brimSize.x, height: Fig.brimSize.y, depth: Fig.brimSize.z,
                                                   cornerRadius: Fig.brimSize.y * 0.45), deep, name: "brim")
        brim.position = [Fig.brimCentre.x, Fig.headUp + Fig.brimCentre.y, 0]
        brim.orientation = simd_quatf(angle: -Fig.brimDip, axis: [0, 0, 1])
        head.addChild(brim)

        // Arms: a team sleeve, then a bare forearm whose round end is the hand.
        let upper = rod(length: Fig.upperArm, radius: Fig.armRadius)
        let fore = rod(length: Fig.foreArm, radius: Fig.handRadius)
        for (side, name) in [(SpoonBallFigure.Side.left, "Left"), (.right, "Right")] {
            let u = joint("upper\(name)")
            part(upper, paint, "sleeve", in: u, at: [0, -Fig.upperArm / 2, 0])
            let f = joint("fore\(name)")
            part(fore, skin, "forearm", in: f, at: [0, -Fig.foreArm / 2, 0])
            if side == glove { f.addChild(mitt(side: side)) }
        }

        // Legs: deep thighs and shins, rubber shoes pointing forward. On the low graphics tier the shoes go (the
        // shins' round ends stand on the table), two fewer draws a figure.
        let thigh = rod(length: Fig.thigh, radius: Fig.legRadius)
        let shin = rod(length: Fig.shin, radius: Fig.legRadius)
        let sole = MeshResource.generateBox(width: Fig.shoe.x, height: Fig.shoe.y, depth: Fig.shoe.z, cornerRadius: 0.15)
        let shoes = GraphicsSettings.tier > .low
        for name in ["Left", "Right"] {
            part(thigh, deep, "thigh", in: joint("thigh\(name)"), at: [0, -Fig.thigh / 2, 0])
            let s = joint("shin\(name)")
            part(shin, deep, "shin", in: s, at: [0, -Fig.shin / 2, 0])
            if shoes { part(sole, shoe, "shoe", in: s, at: [Fig.shoeAhead, -Fig.shin - 0.12, 0]) }
        }

        KitchenProps.castsShadows(root, true)
        SpoonBallFigureRig(root).apply(Fig.standing)
        figures[key] = root
        return root.clone(recursive: true)
    }

    /// A fielder's oven mitt in the glove forearm's frame (`SpoonBallFigure.mittCentre`): a linen palm over the
    /// hand, a thumb on the inside, a blue cuff round the wrist. The same linen and cuff as the catcher's big mitt.
    private static func mitt(side: SpoonBallFigure.Side) -> Entity {
        let holder = Entity()
        holder.name = "mitt"
        let linen = KitchenMaterial.linen(tint: KitchenPalette.linen, repeats: 3)
        let ball = MeshResource.generateSphere(radius: 1)
        let palm = KitchenProps.model(ball, linen, name: "palm")
        palm.position = Fig.mittCentre
        palm.scale = Fig.mittHalf
        holder.addChild(palm)
        let thumb = KitchenProps.model(ball, linen, name: "thumb")
        // On the inside of the hand (toward the body's middle).
        thumb.position = [Fig.thumbCentre.x, Fig.thumbCentre.y, -side.sign * Fig.thumbCentre.z]
        thumb.scale = Fig.thumbHalf
        holder.addChild(thumb)
        let cuff = KitchenProps.model(.generateCylinder(height: Fig.cuffHeight, radius: Fig.cuffRadius),
                                      KitchenMaterial.matteFood(Tint.hem), name: "cuff")
        cuff.position = [0, Fig.cuffAt, 0]
        holder.addChild(cuff)
        return holder
    }
}

/// One figure's joints, found once when the figure is placed, then turned every frame from a
/// `SpoonBallFigure.Pose`.
@MainActor
struct SpoonBallFigureRig {
    let chest, head: Entity
    let upperLeft, foreLeft, upperRight, foreRight: Entity
    let thighLeft, shinLeft, thighRight, shinRight: Entity
    /// The fielder's oven mitt (nil if the figure has none).
    let mitt: Entity?

    init(_ figure: Entity) {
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
        mitt = figure.findEntity(named: "mitt")
    }

    /// Turns every joint to `pose` (positions and rotations in the body's frame).
    func apply(_ pose: SpoonBallFigure.Pose) {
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
    }

    /// Shows or hides the mitt (the batter and the runners carry none; the catcher's hand is in the big one).
    func showMitt(_ on: Bool) {
        if let mitt, mitt.isEnabled != on { mitt.isEnabled = on }
    }

    private static func set(_ entity: Entity, _ joint: SpoonBallFigure.Joint) {
        let q = joint.rotation
        entity.position = joint.position
        entity.orientation = simd_quatf(ix: q.x, iy: q.y, iz: q.z, r: q.w)
    }
}

/// A figure in the scene: its rig, and what it carries from frame to frame (where it stood, its stride and turn,
/// whether it has the ball, the drive last applied and where that put the glove hand). All values; nothing is
/// allocated per frame, and the joints are only turned again when the drive changes.
@MainActor
struct SpoonBallFigureState {
    typealias Fig = SpoonBallFigure
    let rig: SpoonBallFigureRig
    var stride: Float = 0
    var yaw: Float?
    var stood: SIMD3<Float>?
    var watch = Fig.BallWatch()
    var drive: Fig.Drive?
    /// The glove hand in the body's frame, as last posed.
    var glove = SIMD3<Float>(0, Fig.hipY, 0)

    init(_ figure: Entity) { rig = SpoonBallFigureRig(figure) }

    /// How much it runs, from how far its feet moved since last frame (`delta` seconds); and the way it moved.
    /// A jump across the table (a runner's slot handed to another runner) is not a run, and it turns at once.
    mutating func gait(feet: SIMD3<Float>, delta: Float) -> (run: Float, heading: Float?) {
        var speed: Float = 0
        var heading: Float?
        if let stood, delta > 0 {
            let d = (feet - stood) * SIMD3(1, 0, 1)
            let moved = simd_length(d)
            if moved < 6 {
                speed = moved / delta
                heading = Fig.yaw(facing: d)
            } else {
                yaw = nil
            }
        }
        stood = feet
        let run = Fig.running(speed: speed)
        stride = Fig.advance(stride: stride, speed: run > 0 ? speed : 0, delta: delta)
        return (run, heading)
    }

    /// Turns toward `target` (eased; at once the first time), returning the turn now.
    mutating func turn(toward target: Float?, delta: Float) -> Float {
        var now = yaw ?? target ?? 0
        if let target { now = Fig.turn(now, toward: target, delta: delta) }
        yaw = now
        return now
    }

    /// Sets the figure's entity (feet, turn, scale) and its "body" (tip, lift) to `place`. `laid` of the tip (a
    /// lay-out) goes on `tilt`, the node between the entity and the body that the whole figure hangs from; the
    /// rest of it (a dive's stretch, the pitcher's rock) on the body. Both turn about the same axis through the
    /// feet, so together they tip the figure by `place.tip`.
    func place(_ place: Fig.Placement, entity: Entity, body: Entity, tilt: Entity? = nil, laid: Float = 0) {
        if simd_distance(entity.position, place.feet) > 0.0001 { entity.position = place.feet }
        entity.orientation = simd_quatf(angle: place.yaw, axis: [0, 1, 0])
        if abs(entity.scale.x - place.scale) > 0.0001 { entity.scale = SIMD3(repeating: place.scale) }
        var bodyTip = place.tip
        if let tilt {
            tilt.orientation = simd_quatf(angle: -laid, axis: [0, 0, 1])
            bodyTip -= laid
        }
        body.position = [0, place.lift, 0]
        body.orientation = simd_quatf(angle: -bodyTip, axis: [0, 0, 1])
    }

    /// Poses the joints for `drive` (only when it changed).
    mutating func pose(_ drive: Fig.Drive) {
        guard drive != self.drive else { return }
        let pose = Fig.pose(drive)
        rig.apply(pose)
        glove = pose.gloveHand
        self.drive = drive
    }

    /// Carries the stride, turn and footing over from the figure this one replaces (a team change).
    mutating func carry(from old: SpoonBallFigureState?) {
        guard let old else { return }
        stride = old.stride
        yaw = old.yaw
        stood = old.stood
    }
}
#endif
