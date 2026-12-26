#if os(iOS)
import SwiftUI
import RealityKit
import RealtimeKit
import GameCore

/// The player's character as the tiny person the games play with (`TinyPersonLook`), in
/// their own shirt, standing on a plate facing the player, so making a character feels like making the one that
/// goes out and plays. It holds still: a horizontal drag turns it round (with a little carry when let go), and a
/// small round button in the top corner, shown only while it is turned away, eases it back to face the front
/// (snaps under Reduce Motion, which also drops the carry). Rebuilt as the look changes, keeping the turn the
/// player left it at. The small icons are pictures of the same person.
struct AvatarFigurePreview: View {
    let look: AvatarLook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage = AvatarFigureStage()
    /// The turn when the current drag began, and whether the drag is a sideways one (a mostly vertical drag is
    /// left to the sheet's scrolling).
    @State private var dragStart: Float?
    @State private var sideways: Bool?

    /// How far a drag turns the figure: about a half turn across a 260 pt wide card.
    private static let radiansPerPoint: Float = .pi / 260

    var body: some View {
        ZStack(alignment: .topTrailing) {
            figureView
            if stage.turnedAway { faceFrontButton }
        }
        .animation(reduceMotion ? nil : AppTheme.Motion.hop, value: stage.turnedAway)
    }

    private var figureView: some View {
        let stage = self.stage, look = self.look, still = reduceMotion
        return RealityView { content in
            content.camera = .virtual
            stage.setUp()
            content.add(stage.root)
            stage.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak turntable = stage] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated { turntable?.step(delta) }
            }
        } update: { _ in
            stage.still = still
            stage.show(look)
        }
        .contentShape(.rect)
        .simultaneousGesture(turnGesture)
        .accessibilityElement()
        .accessibilityLabel(Text("Your character in 3D"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: stage.turn(by: .pi / 4)
            case .decrement: stage.turn(by: -.pi / 4)
            @unknown default: break
            }
        }
    }

    /// Eases the figure back to facing front; shown only while it is turned away.
    private var faceFrontButton: some View {
        Button {
            stage.faceFront(snap: reduceMotion)
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(AppTheme.Ink.primary)
                .frame(width: 34, height: 34)
                .background(AppTheme.Surface.card, in: .circle)
                .glazeFinish(Circle())
                .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
                .elevation(.contact)
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.pressable)
        .padding(AppTheme.Spacing.xs)
        .accessibilityLabel(Text("Face front"))
        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
    }

    /// A sideways drag turns the figure about its upright axis; let go, it carries on a little and slows.
    private var turnGesture: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let t = value.translation
                if sideways == nil { sideways = abs(t.width) > abs(t.height) }
                guard sideways == true else { return }
                if dragStart == nil { dragStart = stage.beginDrag() }
                // Measured from where this sideways drag was decided, so it starts without a jump.
                stage.drag(to: (dragStart ?? 0) + Float(t.width) * Self.radiansPerPoint)
            }
            .onEnded { value in
                if sideways == true {
                    let carry = Float(value.predictedEndTranslation.width - value.translation.width)
                    stage.endDrag(spin: reduceMotion ? 0 : carry * Self.radiansPerPoint * 2.5)
                }
                dragStart = nil
                sideways = nil
            }
    }
}

/// The preview's little scene: a plate on a turntable, the figure on it, the kitchen's lights and a camera in
/// front, a touch above the figure's middle. The turntable is turned by the player (`drag`), carries a fling on
/// a little (`endDrag`), and eases back to the front on request (`faceFront`).
@MainActor
@Observable
final class AvatarFigureStage {
    /// Whether the figure is turned far enough from the front that the face-front button shows. Changes only when
    /// it crosses the line, so the view is not redrawn every frame.
    private(set) var turnedAway = false

    @ObservationIgnored let root = Entity()
    @ObservationIgnored var subscription: EventSubscription?
    @ObservationIgnored var still = false
    @ObservationIgnored private let turntable = Entity()
    @ObservationIgnored private var figure: Entity?
    @ObservationIgnored private var shown: AvatarLook?
    @ObservationIgnored private var building: Task<Void, Never>?
    /// The turn about the upright axis (0 faces the camera; positive turns the figure's front to the screen's right).
    @ObservationIgnored private var angle: Float = 0
    /// The carry after a fling (radians a second), and the turn being eased to (nil when none).
    @ObservationIgnored private var spin: Float = 0
    @ObservationIgnored private var target: Float?
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var isSetUp = false

    /// How far from the front counts as turned away (about 10 degrees), how fast a fling's carry dies away (per
    /// second) and how fast the face-front ease closes the gap.
    static let awayAngle: Float = 0.18
    static let spinDecay: Float = 4
    static let easeRate: Float = 7
    /// The fastest a fling carries on (radians a second): a quick flick turns it about a turn, no more.
    static let maxSpin: Float = 9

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
        shown = look
        building?.cancel()
        building = Task { [weak self] in
            let fresh = await TinyPersonLook.made(TinyPerson.Person(look),
                                                  colours: .person(look, paint: AvatarPalettes.shirt(look.shirt), inScene: true), detail: .close)
            // The old one stays until the new one is ready; a quicker tap has already asked for another.
            guard let self, !Task.isCancelled else { return }
            self.figure?.removeFromParent()
            fresh.position = [0, Self.floor, 0]
            fresh.addChild(KitchenProps.contactShadow(radius: 1.9))
            self.turntable.addChild(fresh)
            self.figure = fresh
        }
    }

    /// A drag begins: any carry or ease stops, and the turn it starts from.
    func beginDrag() -> Float {
        dragging = true
        spin = 0
        target = nil
        return angle
    }

    func drag(to turn: Float) {
        angle = turn
        apply()
    }

    /// The drag ends, carrying on at `spin` radians a second.
    func endDrag(spin: Float) {
        dragging = false
        self.spin = min(max(spin, -Self.maxSpin), Self.maxSpin)
    }

    /// Turns by `delta` (VoiceOver's adjust): eased, or at once under Reduce Motion.
    func turn(by delta: Float) {
        spin = 0
        if still {
            angle += delta
            apply()
        } else {
            target = (target ?? angle) + delta
        }
    }

    /// Back to facing the camera the short way round: eased, or at once (`snap`, under Reduce Motion).
    func faceFront(snap: Bool) {
        spin = 0
        angle = Self.wrapped(angle)
        if snap {
            target = nil
            angle = 0
            apply()
        } else {
            target = 0
        }
    }

    /// One frame: a fling's carry slowing to a stop, or an ease closing on its target.
    func step(_ delta: Double) {
        guard !dragging else { return }
        let dt = Float(min(delta, 0.1))
        if let goal = target {
            let gap = goal - angle
            if abs(gap) < 0.002 {
                angle = goal
                target = nil
            } else {
                angle += gap * min(1, dt * Self.easeRate)
            }
            apply()
        } else if spin != 0 {
            angle += spin * dt
            spin *= exp(-Self.spinDecay * dt)
            if abs(spin) < 0.05 { spin = 0 }
            apply()
        }
    }

    private func apply() {
        turntable.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
        let away = abs(Self.wrapped(angle)) > Self.awayAngle
        if away != turnedAway { turnedAway = away }
    }

    /// `a` wrapped into -pi...pi.
    static func wrapped(_ a: Float) -> Float {
        var w = a.truncatingRemainder(dividingBy: 2 * .pi)
        if w > .pi { w -= 2 * .pi } else if w < -.pi { w += 2 * .pi }
        return w
    }
}
#endif
