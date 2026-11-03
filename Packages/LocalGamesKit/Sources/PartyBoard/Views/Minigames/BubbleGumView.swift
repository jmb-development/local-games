#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Bubble Trouble: press and hold the big pink pad to blow; the bubble grows while you hold and starts to
/// wobble at the public `wobbleAt`. Let go to bank it. Released bubbles of everyone float in a row; whether they
/// popped is revealed in the results.
///
/// The hold is timed here with the device's own uptime, from touch-down to lift, not with the minigame clock:
/// that clock can be re-anchored mid-game (a phone that missed the intro calibrates it on the host's countdown),
/// and a press timed across a re-anchor used to read as a 0 s hold. Before the press the gum lies flat; the
/// moment a finger lands it puffs up (with a tap of haptics) and keeps growing, so a press always shows at once.
/// A lift under `BubbleGum.minHold` is a slip: nothing is sent and the player can press again.
struct BubbleGumView: View {
    let view: BubbleGum.View
    let mine: MiniPrivate?
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    /// Device uptime when the finger went down.
    @State private var pressedAt: Double?
    @State private var released: Double?
    @State private var presses = 0
    @State private var slipped = false

    var body: some View {
        let done = released != nil || (mine?.done ?? false)
        VStack(spacing: 16) {
            Text(headline(done: done))
                .font(.title2.weight(.heavy))
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .animation(.snappy, value: headline(done: done))
            TimelineView(.animation) { timeline in
                let hold = currentHold()
                let wobbling = pressedAt != nil && hold >= view.wobbleAt
                let jitter = wobbling ? sin(timeline.date.timeIntervalSinceReferenceDate * 40) * 0.04 : 0
                let size = Self.size(hold: hold, blowing: pressedAt != nil || done)
                ZStack {
                    Circle()
                        .fill(Color(paletteIndex: 7).opacity(0.85).gradient)
                        .overlay {
                            Circle().fill(.white.opacity(0.35))
                                .frame(width: size * 0.2, height: size * 0.2)
                                .offset(x: -size * 0.2, y: -size * 0.2)
                        }
                        .frame(width: size, height: size)
                        .scaleEffect(x: 1 + jitter, y: 1 - jitter)
                        .animation(.spring(response: 0.18, dampingFraction: 0.55), value: pressedAt != nil)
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
                .scaleEffect(pressedAt != nil ? 0.88 : 1)
                .animation(.spring(response: 0.15, dampingFraction: 0.6), value: pressedAt != nil)
                .opacity(done ? 0.5 : 1)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !done, pressedAt == nil else { return }
                            pressedAt = MiniClock.uptime()
                            slipped = false
                            presses += 1
                        }
                        .onEnded { _ in release() }
                )
                .accessibilityLabel(Text("Blow"))
                .accessibilityAddTraits(.isButton)
        }
        .fontDesign(.rounded)
        .padding(16)
        .sensoryFeedback(.impact(weight: .light), trigger: presses)
        .sensoryFeedback(.impact(weight: .medium), trigger: released != nil)
        .sensoryFeedback(.warning, trigger: slipped)
    }

    private func headline(done: Bool) -> String {
        if done { return "Bubble banked! Fingers crossed" }
        if pressedAt != nil { return "Let go before it pops!" }
        if slipped { return "Too quick! Press and hold to blow" }
        return "Press and hold to blow"
    }

    /// Bubble diameter: flat gum before the press, an instant puff on touch-down, then steady growth.
    static func size(hold: Double, blowing: Bool) -> CGFloat {
        guard blowing else { return 44 }
        return 64 + 26 * CGFloat(min(1, hold / 0.12)) + CGFloat(hold) * 48
    }

    private func currentHold() -> Double {
        if let released { return released }
        if let mineHold = mine?.value, mine?.done == true { return mineHold }
        guard let pressedAt else { return 0 }
        return max(0, MiniClock.uptime() - pressedAt)
    }

    private func release() {
        guard released == nil, mine?.done != true, let start = pressedAt else { return }
        let hold = min(max(0, MiniClock.uptime() - start), BubbleGum.maxHold(wobbleAt: view.wobbleAt))
        pressedAt = nil
        guard hold >= BubbleGum.minHold else {
            slipped = true   // a slip of the finger: press again
            return
        }
        released = hold
        send(.mark(0, t: hold))
    }
}
#endif
