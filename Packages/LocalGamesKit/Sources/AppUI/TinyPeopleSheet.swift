#if os(iOS) && DEBUG
import SwiftUI
import RealityKit
import RealtimeKit
import GameCore

/// DEBUG only: the tiny people (`TinyPerson`) by themselves, for judging them by eye.
///
/// - `-LGDebugScreen tiny-people`: six different ones up close, as the avatar maker will show them
/// - `-LGDebugScreen tiny-hair`: every cut of hair, as light and as small as the games draw them
/// - `-LGDebugScreen tiny-poses`: standing, running, batting and waving at a game's size and angle; the front row bent by
///   `TinyPersonRig` as in a game, the back row built bent by `TinyPerson.Model.posed`, so the two rows should match
/// - `-LGDebugScreen tiny-tones`: every tone of skin on two people, beside its swatch and portrait, which it should match
struct TinyPeopleSheet: View {
    enum Page: String, Identifiable {
        case people = "tiny-people", hair = "tiny-hair", poses = "tiny-poses", tones = "tiny-tones"
        var id: String { rawValue }
    }
    let page: Page
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let page = self.page
        RealityView { content in
            content.camera = .virtual
            let root = Entity()
            let camera = PerspectiveCamera()
            switch page {
            case .people: Self.people(root, camera)
            case .hair: Self.hair(root, camera)
            case .poses: Self.poses(root, camera)
            case .tones: Self.tones(root, camera)
            }
            root.addChild(camera)
            content.add(root)
        }
        .background(KitchenPalette.wall.color)
        .overlay(alignment: .leading) { if page == .tones { swatches } }
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .padding(AppTheme.Spacing.l)
        }
    }

    // MARK: The people

    /// Six people who between them wear most of what there is.
    private static let six: [AvatarLook] = [
        AvatarLook(head: 3, skin: 2, hair: 5, hairColor: 2, shirt: 7, brows: 1, facialHair: 1, cut: 1, undershirt: 4, socks: 2, shoes: 1),
        AvatarLook(head: 3, skin: 2, eyes: 4, mouth: 1, hair: 1, hairColor: 1, shirt: 6, brows: 1, cut: 3, socks: 1, shoes: 3),
        AvatarLook(head: 0, skin: 6, eyes: 1, mouth: 3, hair: 2, hairColor: 7, shirt: 2, brows: 1, cut: 1, socks: 1),
        AvatarLook(head: 1, skin: 4, eyes: 6, hair: 4, hairColor: 11, extra: 2, shirt: 0, brows: 1, socks: 1, shoes: 5),
        AvatarLook(head: 2, skin: 5, mouth: 1, hair: 3, hairColor: 0, extra: 1, shirt: 5, brows: 1, undershirt: 1, socks: 1, shoes: 1),
        AvatarLook(head: 1, skin: 1, hair: 8, hairColor: 3, shirt: 3, build: 2, brows: 2, facialHair: 3, socks: 1, shoes: 4),
    ]

    private static func figure(_ look: AvatarLook, _ detail: TinyPerson.Detail, mark: Int?) -> Entity {
        TinyPersonLook.figure(TinyPerson.Person(look, mark: mark),
                              colours: .person(look, paint: AvatarPalettes.shirt(look.shirt), inScene: true), detail: detail)
    }

    private static func floor(_ root: Entity) {
        let table = ModelEntity(mesh: .generatePlane(width: 200, depth: 200), materials: [KitchenMaterial.wood(.light)])
        root.addChild(table)
    }

    private static func people(_ root: Entity, _ camera: PerspectiveCamera) {
        let shelfHeight: Float = 6.6
        var wave = ToyFigure.Drive(), hips = ToyFigure.Drive()
        wave.hand = [0.35, 4.3, 1.75]
        hips.glove = [0.35, 1.95, -0.62]
        hips.hand = [0.35, 1.95, 0.62]
        hips.elbows = (left: [-0.2, 0.1, -1], right: [-0.2, 0.1, 1])
        for (i, look) in six.enumerated() {
            let person = figure(look, .close, mark: [7, 4, 3, 0, 1, 2][i])
            // Two to a shelf, three shelves up, so they fill an upright phone.
            let shelf = Float(2 - i / 2) * shelfHeight
            person.position = [0, shelf, i % 2 == 0 ? 1.85 : -1.85]
            person.orientation = simd_quatf(angle: i % 2 == 0 ? 0.12 : -0.12, axis: [0, 1, 0])
            TinyPersonRig(person).apply(TinyPerson.pose([ToyFigure.Drive(), wave, hips, ToyFigure.Drive(), hips, wave][i]))
            person.addChild(KitchenProps.contactShadow(radius: 1.7))
            root.addChild(person)
        }
        for i in 0..<3 {
            let board = ModelEntity(mesh: .generateBox(width: 5, height: 0.3, depth: 40, cornerRadius: 0.1),
                                    materials: [KitchenMaterial.wood(.light)])
            board.position = [-0.6, Float(i) * shelfHeight - 0.15, 0]
            root.addChild(board)
        }
        camera.camera.fieldOfViewInDegrees = 30
        camera.look(at: [0, 9.6, 0], from: [40, 12.5, 0], relativeTo: nil)
        KitchenLighting.install(on: root, unit: 0.1, focus: [0, 8, 0], span: 24, cameraYaw: 0)
    }

    private static func hair(_ root: Entity, _ camera: PerspectiveCamera) {
        var cuts: [(Int, Int)] = []
        for hair in AvatarLook.hairNames.indices {
            for cut in AvatarLook.cutNames(hair: hair).indices { cuts.append((hair, cut)) }
        }
        for (i, (hair, cut)) in cuts.enumerated() {
            let look = AvatarLook(head: i % 4, skin: [1, 3, 5, 6, 2, 7, 0, 4][i % 8], eyes: [0, 6, 7, 8, 3, 2][i % 6],
                                  mouth: i % 6, hair: hair, hairColor: [1, 2, 3, 8, 9, 11, 4][i % 7], extra: [0, 0, 7, 1, 0, 4, 3][i % 7],
                                  shirt: i % 8, brows: 1 + i % 3, cut: cut, socks: 1, shoes: i % 6)
            let person = figure(look, .game, mark: i % 8)
            // Five across, six down, each a little turned so the side of the hair shows.
            person.position = [0, Float(2 - i / 5) * 6.7, (2 - Float(i % 5)) * 3.5]
            person.orientation = simd_quatf(angle: i % 2 == 0 ? 0.45 : -0.45, axis: [0, 1, 0])
            root.addChild(person)
        }
        camera.camera.fieldOfViewInDegrees = 30
        camera.look(at: [0, -0.5, 0], from: [77, 2.5, 0], relativeTo: nil)
        KitchenLighting.install(on: root, unit: 0.1, focus: [0, 0, 0], span: 60, cameraYaw: 0)
    }

    private static func tones(_ root: Entity, _ camera: PerspectiveCamera) {
        for tone in 0..<AvatarLook.skinCount {
            for (i, look) in toned(tone).enumerated() {
                let person = figure(look, .game, mark: nil)
                person.position = [0, (3.5 - Float(tone)) * 7.1 - 3, 1.5 - Float(i) * 5]
                root.addChild(person)
            }
        }
        camera.camera.fieldOfViewInDegrees = 30
        camera.look(at: [0, 0, 0], from: [106, 0, 0], relativeTo: nil)
        KitchenLighting.install(on: root, unit: 0.1, focus: [0, 0, 0], span: 60, cameraYaw: 0)
    }

    /// Two people with skin of `tone`: one with nothing over their face, one with some of everything.
    private static func toned(_ tone: Int) -> [AvatarLook] {
        [AvatarLook(head: 0, skin: tone, hair: 0, shirt: tone),
         AvatarLook(head: tone % 4, skin: tone, eyes: tone % 3 * 3, mouth: 1, hair: 1 + tone % 5, hairColor: (tone + 1) % 5, shirt: (tone + 3) % 8, brows: 1)]
    }

    /// Beside them, the swatch that a player taps for each tone, and the round portrait.
    private var swatches: some View {
        VStack(spacing: 0) {
            ForEach(0..<AvatarLook.skinCount, id: \.self) { tone in
                HStack(spacing: AppTheme.Spacing.s) {
                    Circle().fill(AvatarPalettes.skin(tone).color).frame(width: 48, height: 48)
                    AvatarPortrait(look: Self.toned(tone)[1], colorIndex: tone).frame(width: 60, height: 60)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(.leading, AppTheme.Spacing.s)
    }

    private static func poses(_ root: Entity, _ camera: PerspectiveCamera) {
        floor(root)
        var run = ToyFigure.Drive(), bat = ToyFigure.Drive(), wave = ToyFigure.Drive()
        run.run = 1
        run.stride = 1.2
        bat.twist = 0.5
        bat.crouch = 0.15
        bat.grip = (lead: [0.75, 2.6, 0.55], rear: [0.65, 2.85, 0.75])
        wave.hand = [0.35, 4.3, 1.75]
        for (i, drive) in [ToyFigure.Drive(), run, bat, wave].enumerated() {
            let look = six[i + 1], person = TinyPerson.Person(look, teamCap: i == 2, mark: nil), pose = TinyPerson.pose(drive)
            let colours = TinyPaint.Colours.person(look, paint: AvatarPalettes.shirt(look.shirt), inScene: true)
            let z = (1.5 - Float(i)) * 3.6
            let moved = TinyPersonLook.figure(person, colours: colours, detail: .game)
            moved.position = [3.5, 0, z]
            moved.orientation = simd_quatf(angle: 0.5, axis: [0, 1, 0])
            TinyPersonRig(moved).apply(pose)
            moved.addChild(KitchenProps.contactShadow(radius: 1.7))
            root.addChild(moved)
            let model = TinyPerson.model(person, .game)
            let bent = ModelEntity(mesh: TinyPersonLook.resource(model.posed(pose)) ?? .generateSphere(radius: 1),
                                   materials: [TinyPersonLook.material(look, colours, light: model.faceLight, .game, key: "poses-\(i)")])
            bent.position = [-3.5, 0, z]
            bent.orientation = moved.orientation
            bent.addChild(KitchenProps.contactShadow(radius: 1.7))
            root.addChild(bent)
        }
        camera.camera.fieldOfViewInDegrees = 40
        camera.look(at: [0, 2.2, 0], from: [40, 23, 0], relativeTo: nil)
        KitchenLighting.install(on: root, unit: 0.1, focus: [0, 2, 0], span: 40, cameraYaw: 0)
    }
}
#endif
