#if os(iOS) && DEBUG
import SwiftUI
import RealityKit
import RealtimeKit
import GameCore

/// DEBUG only (`-LGDebugScreen lineup`): sixteen generated characters side by side, for judging the figures and
/// the generator by eye. The back row in their own shirts, bare-headed; the front row in Spoon Ball's two kits
/// with the team cap (the first front figure is my own character), seen from a game-like 30 degrees down.
struct AvatarLineupSheet: View {
    let own: AvatarLook?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let own = self.own
        RealityView { content in
            content.camera = .virtual
            let root = Entity()
            let back = AvatarLook.lineup(seed: "debug-lineup-back", count: 8)
            let front = [own ?? AvatarLook.seeded("me")] + AvatarLook.lineup(seed: "debug-lineup-front", count: 7)
            // A four by four grid seen from the front: rows going away (-X), four across (Z). The back two rows
            // in their own shirts, the front two in the two kits.
            func place(_ f: Entity, _ i: Int) {
                f.position = [Float(-(i / 4)) * 5 + 7.5, 0, (Float(i % 4) - 1.5) * 4.2]
                root.addChild(f)
            }
            for (i, look) in front.enumerated() {
                let team = i < 4 ? 0 : 1
                let palette = ToyFigurePalette(key: "spoonball-figure-\(team)", team: TeamColor.spoonBall[team])
                place(ToyFigureLook.figure(palette: palette,
                                           outfit: ToyFigure.Outfit(cap: true, band: team == 1, mitt: .left),
                                           look: look), i)
            }
            for (i, look) in back.enumerated() {
                place(ToyFigureLook.figure(palette: .own(look), outfit: ToyFigure.Outfit(cap: false), look: look), 8 + i)
            }
            // A portrait phone shows about 19 degrees across through a 40 degree lens: four figures (about 17
            // units) fit at about 52 units, looking down 30 degrees.
            let camera = PerspectiveCamera()
            camera.camera.fieldOfViewInDegrees = 40
            camera.look(at: [0, 2.5, 0], from: [45, 28, 0], relativeTo: nil)
            root.addChild(camera)
            KitchenLighting.install(on: root, unit: 0.1, focus: [0, 2, 0], span: 40, cameraYaw: 0)
            content.add(root)
        }
        .background(KitchenPalette.wall.color)
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .padding(AppTheme.Spacing.l)
        }
    }
}
#endif
