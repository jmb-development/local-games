#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Bubble Trouble: press and hold the big pink pad to blow; the bubble grows while you hold and starts to
/// wobble at the public `wobbleAt`. Let go to bank it (the hold time is measured here). Released bubbles of
/// everyone float in a row; whether they popped is revealed in the results.
struct BubbleGumView: View {
    let view: BubbleGum.View
    let mine: MiniPrivate?
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    @State private var pressedAt: Double?
    @State private var released: Double?

    var body: some View {
        let done = released != nil || (mine?.done ?? false)
        VStack(spacing: 16) {
            Text(done ? "Bubble banked! Fingers crossed" : (pressedAt == nil ? "Press and hold to blow" : "Let go before it pops!"))
                .font(.title2.weight(.heavy))
                .multilineTextAlignment(.center)
            TimelineView(.animation) { timeline in
                let hold = currentHold()
                let wobbling = pressedAt != nil && hold >= view.wobbleAt
                let jitter = wobbling ? sin(timeline.date.timeIntervalSinceReferenceDate * 40) * 0.04 : 0
                ZStack {
                    Circle()
                        .fill(Color(paletteIndex: 7).opacity(0.85).gradient)
                        .overlay { Circle().fill(.white.opacity(0.35)).frame(width: 24, height: 24).offset(x: -20, y: -20) }
                        .frame(width: 60 + CGFloat(hold) * 48, height: 60 + CGFloat(hold) * 48)
                        .scaleEffect(x: 1 + jitter, y: 1 - jitter)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: hold >= BubbleGum.maxHold(wobbleAt: view.wobbleAt)) { _, over in
                    if over { release() }   // it would have popped long ago: let go for them
                }
            }
            HStack(spacing: 10) {
                ForEach(view.bubbles, id: \.player) { b in
                    VStack(spacing: 2) {
                        Circle().fill(Color(player: partyPlayer(b.player, in: players)).opacity(0.7))
                            .frame(width: 18 + CGFloat(b.hold) * 6, height: 18 + CGFloat(b.hold) * 6)
                        PlayerAvatarView(player: partyPlayer(b.player, in: players), size: 24)
                    }
                }
            }
            .frame(minHeight: 60)
            Circle()
                .fill(Color(paletteIndex: 7).gradient)
                .overlay {
                    Image(systemName: done ? "checkmark" : "hand.point.up.fill")
                        .font(.system(size: 40, weight: .black))
                        .foregroundStyle(.white)
                }
                .frame(width: 120, height: 120)
                .scaleEffect(pressedAt != nil ? 0.9 : 1)
                .opacity(done ? 0.5 : 1)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !done, pressedAt == nil else { return }
                            pressedAt = clock.elapsed()
                        }
                        .onEnded { _ in release() }
                )
                .accessibilityLabel(Text("Blow"))
                .accessibilityAddTraits(.isButton)
        }
        .fontDesign(.rounded)
        .padding(16)
        .sensoryFeedback(.impact(weight: .medium), trigger: released != nil)
    }

    private func currentHold() -> Double {
        if let released { return released }
        if let mineHold = mine?.value, mine?.done == true { return mineHold }
        guard let pressedAt else { return 0 }
        return max(0, clock.elapsed() - pressedAt)
    }

    private func release() {
        guard released == nil, mine?.done != true, let start = pressedAt else { return }
        let hold = min(max(0, clock.elapsed() - start), BubbleGum.maxHold(wobbleAt: view.wobbleAt))
        released = hold
        send(.mark(0, t: hold))
    }
}
#endif
