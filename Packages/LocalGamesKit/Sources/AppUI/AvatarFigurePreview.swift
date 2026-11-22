#if os(iOS)
import SwiftUI
import RealityKit
import RealtimeKit
import GameCore

/// The player's character as the 3D toy person the games put on the field (`ToyFigureLook.figure(look:)`), in
/// their own shirt, standing on a plate and slowly turning, so making a character feels like making the one that
/// goes out and plays. Rebuilt as the look changes; after a change to the face or the hair it turns to face the
/// camera and holds there a moment, so the change is seen, then turns on. Under Reduce Motion it holds still,
/// turned a little toward the left so the face and one side both show. The 2D portrait stays for the small icons.
struct AvatarFigurePreview: View {
    let look: AvatarLook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage = AvatarFigureStage()

    var body: some View {
        let stage = self.stage, look = self.look, still = reduceMotion
        RealityView { content in
            content.camera = .virtual
            stage.setUp()
            content.add(stage.root)
            stage.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak stage] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated { stage?.spin(delta) }
            }
        } update: { _ in
            stage.still = still
            stage.show(look)
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Your character in 3D"))
    }
}

/// The preview's little scene: a plate on a turntable, the figure on it, the kitchen's lights and a camera in
/// front, a touch above the figure's middle.
@MainActor
final class AvatarFigureStage {
    let root = Entity()
    var subscription: EventSubscription?
    var still = false
    private let turntable = Entity()
    private var figure: Entity?
    private var shown: AvatarLook?
    private var angle: Float = 0.5
    private var isSetUp = false
    /// Seconds left facing the camera after a change (`show`), and the turn it faces then.
    private var facing: Double = 0
    private var facingAngle: Float = 0
    /// How long a change holds the figure facing the camera.
    static let faceHold: Double = 2.5

    /// The plate's kit unit (its flat middle about 2.3 figure units across, room for the shoes) and how high its
    /// floor is.
    private static let plateUnit: Float = 0.3
    private static var floor: Float { 0.8 * plateUnit }

    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        // The camera: a 30 degree lens about 14 units out shows the figure (6 tall, a little more with hair or a
        // hat) with room above and below: 2 x 14 x tan 15 = 7.5 units tall at the figure.
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 30
        camera.look(at: [0, 3.0, 0], from: [13.6, 5.2, 0], relativeTo: nil)
        root.addChild(camera)
        KitchenLighting.install(on: root, unit: 0.1, focus: [0, 3, 0], span: 14, cameraYaw: 0)
        let plate = KitchenProps.plate(unit: Self.plateUnit)
        turntable.addChild(plate)
        turntable.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
        root.addChild(turntable)
    }

    /// Puts `look` on the turntable (only when it changed): the person in their own shirt, no team cap.
    func show(_ look: AvatarLook) {
        guard look != shown else { return }
        if let shown {
            // The face and the hair face the camera straight on; a body change (build, height, shirt) shows best
            // a little turned.
            let body: [AvatarLook.Part] = [.build, .height, .shirt]
            let changed = AvatarLook.Part.allCases.filter { shown[$0] != look[$0] }
            facingAngle = changed.allSatisfy { body.contains($0) } ? 0.5 : 0
            facing = Self.faceHold
        }
        shown = look
        figure?.removeFromParent()
        let fresh = ToyFigureLook.figure(palette: .own(look), outfit: ToyFigure.Outfit(cap: false), scale: 1, look: look)
        fresh.position = [0, Self.floor, 0]
        fresh.addChild(KitchenProps.contactShadow(radius: 2.1))
        turntable.addChild(fresh)
        figure = fresh
    }

    /// Turns slowly (a full turn about every 16 seconds), easing round to face the camera for a moment after a
    /// change (the short way round); under Reduce Motion it eases to a still three-quarter view.
    func spin(_ delta: Double) {
        func ease(to target: Float, rate: Float) {
            var gap = (target - angle).truncatingRemainder(dividingBy: 2 * .pi)
            if gap > .pi { gap -= 2 * .pi } else if gap < -.pi { gap += 2 * .pi }
            angle += gap * min(1, Float(delta) * rate)
        }
        if still {
            ease(to: facing > 0 ? facingAngle : 0.5, rate: 6)
            facing = max(0, facing - delta)
        } else if facing > 0 {
            ease(to: facingAngle, rate: 5)
            facing = max(0, facing - delta)
        } else {
            angle = (angle + Float(delta) * 0.4).truncatingRemainder(dividingBy: 2 * .pi)
        }
        turntable.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
    }
}
#endif
