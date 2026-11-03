#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Blind Egg Timer: the target, a big kitchen timer whose digits blur out after `visibleFor` seconds, and a
/// huge Stop button.
struct EggTimerView: View {
    let view: EggTimer.View
    let mine: MiniPrivate?
    /// Everyone in the minigame, in seat order.
    let everyone: [PlayerID]
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    @State private var stoppedAt: Double?

    var body: some View {
        let stopped = stoppedAt ?? mine?.value
        VStack(spacing: 16) {
            DoneStrip(ids: everyone, done: Set(view.stopped), players: players, me: me)
            VStack(spacing: 4) {
                Text("Stop at exactly")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(String(format: "%.2f s", view.target))
                    .font(.system(size: 52, weight: .black))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            TimelineView(.animation) { _ in
                let t = stopped ?? clock.elapsed()
                let hidden = stopped == nil && t > EggTimer.visibleFor
                ZStack {
                    Circle()
                        .fill(Color(paletteIndex: 3).gradient)
                        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                    Text(String(format: "%.2f", t))
                        .font(.system(size: 64, weight: .black))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 16)
                        .foregroundStyle(.black.opacity(0.8))
                        .blur(radius: hidden ? 14 : 0)
                        .opacity(hidden ? 0.25 : 1)
                    if hidden {
                        Image(systemName: "eye.slash.fill")
                            .font(.system(size: 44, weight: .bold))
                            .foregroundStyle(.black.opacity(0.6))
                    }
                }
                // Up to 230 pt, shrinking on short phones (375 x 667) so the Stop button stays on screen.
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 230, maxHeight: 230)
                .animation(.easeInOut(duration: 0.4), value: hidden)
            }
            if let stopped {
                Text(String(format: "You stopped at %.2f s", stopped))
                    .font(.title2.weight(.heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
            } else {
                Button {
                    let at = clock.elapsed()
                    stoppedAt = at
                    send(.mark(0, t: at))
                } label: {
                    Label("STOP", systemImage: "stop.fill")
                        .font(.system(size: 34, weight: .black))
                        .frame(maxWidth: .infinity, minHeight: 96)
                }
                .buttonStyle(.glassProminent)
                .tint(Color(paletteIndex: 0))
                .padding(.horizontal, 24)
            }
        }
        .fontDesign(.rounded)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sensoryFeedback(.impact(weight: .heavy), trigger: stoppedAt != nil)
    }
}
#endif
