#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Sprinkle Count: the cupcake top (sprinkles laid out from the public seed, the same on every phone) for
/// `showFor` seconds, then the question and four big number buttons.
struct SprinkleCountView: View {
    let view: SprinkleCount.View
    let mine: MiniPrivate?
    /// Everyone in the minigame, in seat order.
    let everyone: [PlayerID]
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    @State private var picked: Int?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let asking = clock.elapsed() >= SprinkleCount.showFor
            VStack(spacing: 18) {
                DoneStrip(ids: everyone, done: Set(view.answered), players: players, me: me)
                if asking {
                    question
                } else {
                    Text("Count the colours!")
                        .font(.title2.weight(.heavy))
                    CupcakeTop(view: view)
                        .frame(maxWidth: 360, maxHeight: 360)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .fontDesign(.rounded)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: asking)
        }
    }

    private var question: some View {
        let color = SprinkleCount.colors[view.asked]
        let chosen = picked ?? mine?.picks.first
        return VStack(spacing: 18) {
            Text("How many")
                .font(.title2.weight(.semibold))
            Text(SprinkleCount.colorNames[view.asked].uppercased())
                .font(.system(size: 46, weight: .black))
                .foregroundStyle(Color(paletteIndex: color))
            Text("sprinkles were there?")
                .font(.title2.weight(.semibold))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(view.options.indices, id: \.self) { i in
                    Button {
                        guard chosen == nil else { return }
                        picked = i
                        send(.answer(i, t: clock.elapsed()))
                    } label: {
                        Text("\(view.options[i])")
                            .font(.system(size: 40, weight: .black))
                            .frame(maxWidth: .infinity, minHeight: 88)
                    }
                    .buttonStyle(.glass)
                    .tint(chosen == i ? Color(paletteIndex: color) : nil)
                    .opacity(chosen == nil || chosen == i ? 1 : 0.4)
                    .disabled(chosen != nil)
                }
            }
            if chosen != nil {
                Text("Locked in!").font(.headline).foregroundStyle(.secondary)
            }
        }
    }
}

/// The cupcake seen from above, with every sprinkle.
struct CupcakeTop: View {
    let view: SprinkleCount.View

    var body: some View {
        let sprinkles = SprinkleCount.layout(seed: view.seed, counts: view.counts)
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                     with: .color(Color(red: 0.55, green: 0.35, blue: 0.2)))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.92, y: c.y - r * 0.92, width: r * 1.84, height: r * 1.84)),
                     with: .color(Color(red: 1.0, green: 0.95, blue: 0.9)))
            for s in sprinkles {
                let p = CGPoint(x: c.x + CGFloat(s.x) * r, y: c.y + CGFloat(s.y) * r)
                let len = r * 0.11, wid = r * 0.035
                var rod = Path(roundedRect: CGRect(x: -len / 2, y: -wid / 2, width: len, height: wid), cornerRadius: wid / 2)
                rod = rod.applying(CGAffineTransform(rotationAngle: CGFloat(s.angle)))
                rod = rod.applying(CGAffineTransform(translationX: p.x, y: p.y))
                ctx.fill(rod, with: .color(Color(paletteIndex: SprinkleCount.colors[s.color])))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel(Text("A cupcake covered in sprinkles"))
    }
}
#endif
