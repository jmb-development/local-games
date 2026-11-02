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
                Text("Flip each pancake when it's golden!")
                    .font(.title3.weight(.heavy))
                    .multilineTextAlignment(.center)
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

/// One pan seen from above with a pancake: pale → golden (1.0) → burnt (`burntFactor`).
struct PanView: View {
    let doneness: Double
    let flipped: Bool

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.height, geo.size.width * 0.6)
            HStack(spacing: 0) {
                ZStack {
                    Circle().fill(Color(white: 0.2).gradient)
                    Circle().fill(Self.color(doneness))
                        .padding(d * 0.1)
                        .overlay {
                            if flipped {
                                Image(systemName: "checkmark")
                                    .font(.system(size: d * 0.28, weight: .black))
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 1, y: 0, z: 0))
                        .animation(.spring(response: 0.4, dampingFraction: 0.6), value: flipped)
                }
                .frame(width: d, height: d)
                Capsule().fill(Color(white: 0.25)).frame(width: d * 0.55, height: d * 0.14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The pancake's colour at a doneness (1 = perfectly golden).
    static func color(_ doneness: Double) -> Color {
        let raw = (r: 0.98, g: 0.93, b: 0.76), gold = (r: 0.92, g: 0.64, b: 0.24), burnt = (r: 0.3, g: 0.18, b: 0.1)
        if doneness <= 1 {
            let k = max(0, doneness)
            return Color(red: raw.r + (gold.r - raw.r) * k, green: raw.g + (gold.g - raw.g) * k,
                         blue: raw.b + (gold.b - raw.b) * k)
        }
        let k = min(1, (doneness - 1) / (PancakeFlip.burntFactor - 1))
        return Color(red: gold.r + (burnt.r - gold.r) * k, green: gold.g + (burnt.g - gold.g) * k,
                     blue: gold.b + (burnt.b - gold.b) * k)
    }
}
#endif
