#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Popcorn Pop: a cast-iron pan with nine spots in a 3 × 3 grid. The public schedule says when and where each
/// kernel pops; this phone shows it on its own clock. Fluffy popcorn is a big buttery puff, a burnt kernel a dark
/// puff of smoke (different symbols, not only colours). Tapping one sends its index with the time measured here,
/// and it vanishes with a +1 or −1.
struct PopcornPopView: View {
    let view: PopcornPop.View
    let mine: MiniPrivate?
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    /// Pops I tapped here, with when (for the little +1 / −1 float).
    @State private var hits: [Int: Double] = [:]
    @State private var good = 0
    @State private var bad = 0

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        let score = hits.isEmpty ? Int(mine?.value ?? 0) : good - bad
        VStack(spacing: 14) {
            MiniScore(value: "\(score)", caption: "Score")
                .animation(.snappy, value: score)
            DoneStrip(ids: view.players, done: [], players: players, me: me, labels: labels)
            TimelineView(.animation) { _ in
                let t = clock.elapsed()
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<PopcornPop.spots, id: \.self) { spot in
                        cell(spot: spot, t: t)
                    }
                }
                .padding(18)
                .background {
                    // A square cast-iron griddle, its rim catching a little warm light.
                    RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
                        .fill(MiniPalette.castIron.color)
                        .overlay {
                            RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
                                .strokeBorder(MiniPalette.castIronRim.color, lineWidth: 5)
                        }
                        .elevation(.resting)
                }
            }
            .frame(maxWidth: 420)
            .frame(maxHeight: .infinity)
            HStack(spacing: 18) {
                Label("Tap", systemImage: "cloud.fill")
                Label("Leave", systemImage: "smoke.fill").foregroundStyle(AppTheme.Ink.secondary)
            }
            .font(.headline.weight(.bold))
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(.horizontal, AppTheme.Spacing.m)
            .padding(.vertical, AppTheme.Spacing.xs)
            .hudSolid()
        }
        .fontDesign(.rounded)
        .padding(16)
        .sensoryFeedback(.impact(weight: .light), trigger: good)
        .sensoryFeedback(.error, trigger: bad)
    }

    private var labels: [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for (i, id) in view.players.enumerated() where i < view.scores.count { out[id] = "\(view.scores[i])" }
        return out
    }

    /// The pop showing on `spot` at `t`, if any (the newest one wins).
    private func pop(on spot: Int, at t: Double) -> Int? {
        view.pops.indices.last { view.pops[$0].spot == spot && view.pops[$0].isUp(at: t) }
    }

    private func tapped(_ index: Int) -> Bool { hits[index] != nil || (mine?.picks.contains(index) ?? false) }

    @ViewBuilder
    private func cell(spot: Int, t: Double) -> some View {
        let index = pop(on: spot, at: t)
        let recent = hits.first { view.pops.indices.contains($0.key) && view.pops[$0.key].spot == spot && t - $0.value < 0.5 }
        ZStack {
            Circle()
                .fill(MiniPalette.castIron.mixed(with: KitchenPalette.rubber, amount: 0.5).color)
                .overlay { Circle().strokeBorder(MiniPalette.castIronRim.color.opacity(0.6), lineWidth: 2) }
            if let index, !tapped(index) {
                let p = view.pops[index]
                let age = t - p.at
                let grow = min(1, age / 0.12)
                let fade = min(1, max(0, (p.at + p.life - t) / 0.15))
                Image(systemName: p.burnt ? "smoke.fill" : "cloud.fill")
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(p.burnt ? MiniPalette.burnt.mixed(with: KitchenPalette.steel, amount: 0.35).color
                                             : KitchenPalette.butter.mixed(with: KitchenPalette.chalk, amount: 0.55).color)
                    .scaleEffect(0.3 + 0.7 * grow)
                    .opacity(fade)
            }
            if let recent {
                let burnt = view.pops[recent.key].burnt
                Text(burnt ? "-1" : "+1")
                    .font(.title.weight(.heavy))
                    .fontDesign(.rounded)
                    .foregroundStyle(burnt ? DesignTokens.Accent.tomato.dark.color : PartyColors.gold)
                    .offset(y: -CGFloat(t - recent.value) * 60)
                    .opacity(1 - (t - recent.value) / 0.5)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .contentShape(.circle)
        .onTapGesture {
            let now = clock.elapsed()
            guard let index = pop(on: spot, at: now) ?? pop(on: spot, at: now - 0.1), !tapped(index) else { return }
            hits[index] = now
            if view.pops[index].burnt { bad += 1 } else { good += 1 }
            send(.answer(index, t: now))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(index.map { view.pops[$0].burnt ? "Burnt kernel" : "Popcorn" } ?? "Empty spot"))
        .accessibilityAddTraits(.isButton)
    }
}
#endif
