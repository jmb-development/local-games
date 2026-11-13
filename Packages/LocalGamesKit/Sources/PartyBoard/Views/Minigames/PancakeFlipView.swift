#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Pancake Flip: three pans stacked down the screen. Each pancake browns live (from its public golden moment,
/// on this phone's clock); tap a pan to flip it. A flipped pancake keeps the colour it had.
struct PancakeFlipView: View {
    let view: PancakeFlip.View
    let mine: MiniPrivate?
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    @State private var flippedAt: [Int: Double] = [:]
    @State private var flips = 0

    var body: some View {
        TimelineView(.animation) { _ in
            let t = clock.elapsed()
            VStack(spacing: 14) {
                MiniHeadline("Flip each pancake when it's golden")
                DoneStrip(ids: view.players, done: doneSet, players: players, me: me, labels: progress)
                ForEach(view.golden.indices, id: \.self) { pan in
                    let done = flippedAt[pan] != nil || (mine?.picks.contains(pan) ?? false)
                    let shown = flippedAt[pan] ?? t
                    Button {
                        guard !done else { return }
                        let at = clock.elapsed()
                        flippedAt[pan] = at
                        flips += 1
                        send(.mark(pan, t: at))
                    } label: {
                        PanView(doneness: shown / view.golden[pan], flipped: done)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)
                    .disabled(done)
                    .accessibilityLabel(Text("Pan \(pan + 1)\(done ? ", flipped" : "")"))
                }
            }
            .fontDesign(.rounded)
            .padding(16)
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: flips)
    }

    private func flipped(_ i: Int) -> Int { i < view.flipped.count ? view.flipped[i] : 0 }

    /// Everyone who has flipped all their pancakes.
    private var doneSet: Set<PlayerID> {
        Set(view.players.indices.filter { flipped($0) >= view.golden.count }.map { view.players[$0] })
    }

    private var progress: [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for (i, id) in view.players.enumerated() { out[id] = "\(flipped(i))/\(view.golden.count)" }
        return out
    }
}

/// One cast-iron pan seen from above with a pancake: pale batter, golden (1.0), then burnt (`burntFactor`). The
/// pancake has a soft darker edge and a butter sheen; a flipped one turns over (once) and shows a sage tick.
struct PanView: View {
    let doneness: Double
    let flipped: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.height, geo.size.width * 0.6)
            HStack(spacing: 0) {
                ZStack {
                    CastIronPan()
                    let colour = Self.color(doneness)
                    Circle()
                        .fill(RadialGradient(colors: [colour, colour, Self.edge(doneness)], center: .center,
                                             startRadius: 0, endRadius: d * 0.4))
                        .overlay {
                            // A pat of butter's sheen, top-left.
                            Ellipse()
                                .fill(KitchenPalette.chalk.color.opacity(0.28))
                                .frame(width: d * 0.22, height: d * 0.12)
                                .offset(x: -d * 0.14, y: -d * 0.16)
                        }
                        .padding(d * 0.11)
                        .rotation3DEffect(.degrees(flipped && !reduceMotion ? 180 : 0), axis: (x: 1, y: 0, z: 0))
                        .animation(AppTheme.Motion.setDown, value: flipped)
                    if flipped {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: d * 0.26, weight: .bold))
                            .foregroundStyle(KitchenPalette.chalk.color, AppTheme.Accent.sage)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: d, height: d)
                // The handle: a cast-iron bar with a wooden grip.
                HStack(spacing: 0) {
                    Rectangle().fill(MiniPalette.castIronRim.color).frame(width: d * 0.16, height: d * 0.09)
                    Capsule()
                        .fill(KitchenPalette.woodDark.color)
                        .overlay { Capsule().strokeBorder(AppTheme.Shadow.warm.opacity(0.3), lineWidth: 1) }
                        .frame(width: d * 0.42, height: d * 0.15)
                }
                .elevation(.contact)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The pancake's colour at a doneness (1 = perfectly golden).
    static func color(_ doneness: Double) -> Color {
        if doneness <= 1 {
            return MiniPalette.batter.mixed(with: MiniPalette.golden, amount: max(0, doneness)).color
        }
        let k = min(1, (doneness - 1) / (PancakeFlip.burntFactor - 1))
        return MiniPalette.golden.mixed(with: MiniPalette.burnt, amount: k).color
    }

    /// The pancake's edge, a little further cooked than its middle.
    static func edge(_ doneness: Double) -> Color { color(doneness + 0.18) }
}
#endif
