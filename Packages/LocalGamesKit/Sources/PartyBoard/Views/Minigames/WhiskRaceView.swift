#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Whisk Race: a big mixing bowl to hammer (every finger counts), the batter rising with my taps, and
/// everyone's progress. Taps are counted here and sent as a running total every `WhiskRace.batchInterval`, plus
/// once more the moment this phone's clock runs out, so the final taps leave at once.
struct WhiskRaceView: View {
    let view: WhiskRace.View
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    @State private var taps = 0
    @State private var sent = 0
    @GestureState private var touches: Set<SpatialEventCollection.Event.ID> = []

    private let duration = WhiskRace.seconds

    var body: some View {
        let best = max(1, view.taps.max() ?? 1, taps)
        VStack(spacing: 14) {
            MiniScore(value: "\(taps)", caption: "Whisks")
            bowl
            VStack(spacing: 6) {
                ForEach(view.players.indices, id: \.self) { i in
                    let id = view.players[i]
                    let count = id == me ? max(taps, view.taps[i]) : view.taps[i]
                    HStack(spacing: 8) {
                        PlayerAvatarView(player: partyPlayer(id, in: players), size: 26)
                        GeometryReader { geo in
                            Capsule().fill(AppTheme.Surface.oat)
                                .overlay(alignment: .leading) {
                                    Capsule()
                                        .fill(Color(player: partyPlayer(id, in: players)))
                                        .overlay {
                                            Capsule().strokeBorder(Color(buttonPaletteIndex: partyPlayer(id, in: players).colorIndex),
                                                                   lineWidth: 1)
                                        }
                                        .frame(width: max(12, geo.size.width * CGFloat(count) / CGFloat(best)))
                                }
                        }
                        .frame(height: 12)
                        Text("\(count)")
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.Ink.primary)
                            .frame(width: 32)
                    }
                    .animation(.snappy, value: count)
                }
            }
            .padding(AppTheme.Spacing.s)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        }
        .fontDesign(.rounded)
        .padding(16)
        .task { await flushLoop() }
    }

    private var bowl: some View {
        let rise = min(1, Double(taps) / 110)
        // A mixing bowl from above: glazed rim, cream inside, the batter rising (spreading) with every whisk.
        return ZStack {
            CeramicPlate(tint: KitchenPalette.glazes[1].color, rim: KitchenPalette.chalk.color)
            Circle()
                .fill(KitchenPalette.ceramic.color)
                .padding(22)
            Circle()
                .fill(KitchenPalette.butter.mixed(with: KitchenPalette.ceramic, amount: 0.35).color)
                .overlay { Circle().strokeBorder(KitchenPalette.crust.color.opacity(0.35), lineWidth: 2) }
                .scaleEffect(0.35 + 0.55 * rise)
                .padding(26)
            Image(systemName: "tornado")
                .font(.system(size: 60, weight: .bold))
                .foregroundStyle(KitchenPalette.steel.mixed(with: KitchenPalette.rubber, amount: 0.45).color)
                .rotationEffect(.degrees(Double(taps) * 23))
        }
        .frame(maxWidth: 300, maxHeight: 300)
        .aspectRatio(1, contentMode: .fit)
        .contentShape(.circle)
        .gesture(
            SpatialEventGesture()
                .updating($touches) { events, touches, _ in
                    for event in events {
                        if event.phase == .active {
                            if touches.insert(event.id).inserted { tap() }
                        } else {
                            touches.remove(event.id)
                        }
                    }
                }
        )
        .animation(.spring(response: 0.15, dampingFraction: 0.5), value: taps)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Whisk"))
        .accessibilityAction { tap() }
    }

    private func tap() {
        guard clock.elapsed() < duration else { return }
        taps += 1
    }

    private func flushLoop() async {
        while !Task.isCancelled {
            // Wake at the buzzer itself rather than up to a batch later, so the last batch goes out immediately.
            let left = duration - clock.elapsed()
            let wait = left > 0 ? min(WhiskRace.batchInterval, left + 0.005) : WhiskRace.batchInterval
            try? await Task.sleep(for: .seconds(wait))
            if taps != sent {
                sent = taps
                send(.taps(taps))
            }
            if clock.elapsed() >= duration && taps == sent { return }
        }
    }
}
#endif
