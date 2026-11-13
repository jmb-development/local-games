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
                    MiniHeadline("Count the colours")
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
        let deep = Color(buttonPaletteIndex: color)
        return VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("How many").font(.title3.weight(.semibold))
                HStack(spacing: AppTheme.Spacing.xs) {
                    // A sprinkle in the colour, beside its name (the name is the cue, the swatch helps).
                    Capsule()
                        .fill(Color(paletteIndex: color))
                        .overlay { Capsule().strokeBorder(deep, lineWidth: 1.5) }
                        .frame(width: 34, height: 12)
                        .rotationEffect(.degrees(-20))
                    Text(SprinkleCount.colorNames[view.asked])
                        .font(.system(size: 40, weight: .heavy, design: .rounded))
                        .foregroundStyle(deep)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Text("sprinkles were there?").font(.title3.weight(.semibold))
            }
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(.horizontal, AppTheme.Spacing.l)
            .padding(.vertical, AppTheme.Spacing.s)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(view.options.indices, id: \.self) { i in
                    let isChosen = chosen == i
                    Button {
                        guard chosen == nil else { return }
                        picked = i
                        send(.answer(i, t: clock.elapsed()))
                    } label: {
                        Text("\(view.options[i])")
                            .textRole(.hudNumeralLarge)
                            .frame(maxWidth: .infinity, minHeight: 84)
                            .foregroundStyle(isChosen ? Color.readableLabel(onButtonPaletteIndex: color) : AppTheme.Ink.primary)
                            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous),
                                      tint: isChosen ? deep : nil)
                            .contentShape(.rect(cornerRadius: AppTheme.Radius.tile))
                    }
                    .buttonStyle(.pressable)
                    .opacity(chosen == nil || isChosen ? 1 : 0.45)
                    .disabled(chosen != nil)
                }
            }
            if chosen != nil {
                Label("Locked in", systemImage: "lock.fill")
                    .font(.headline)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
        }
    }
}

/// The cupcake seen from above, with every sprinkle.
struct CupcakeTop: View {
    let view: SprinkleCount.View

    var body: some View {
        let sprinkles = view.drawnSprinkles
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            // The paper case's pleated edge, the sponge, then the cream frosting.
            let pleats = 36
            var caseEdge = Path()
            for k in 0...pleats {
                let a = Double(k) / Double(pleats) * 2 * Double.pi
                let rr = r * (k % 2 == 0 ? 1 : 0.965)
                let p = CGPoint(x: c.x + CGFloat(cos(a)) * rr, y: c.y + CGFloat(sin(a)) * rr)
                if k == 0 { caseEdge.move(to: p) } else { caseEdge.addLine(to: p) }
            }
            caseEdge.closeSubpath()
            ctx.toyFill(caseEdge, colour: KitchenPalette.glazes[1].color, deep: KitchenPalette.glazes[1].mixed(with: KitchenPalette.chocolate, amount: 0.35).color, lift: 2)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.93, y: c.y - r * 0.93, width: r * 1.86, height: r * 1.86)),
                     with: .color(KitchenPalette.crust.color))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.88, y: c.y - r * 0.88, width: r * 1.76, height: r * 1.76)),
                     with: .color(KitchenPalette.ceramic.color))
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
