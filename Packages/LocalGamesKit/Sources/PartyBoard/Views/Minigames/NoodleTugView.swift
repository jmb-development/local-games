#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Noodle Tug: the two teams at either end of a long wavy noodle, the knot sliding toward whichever side is
/// pulling harder, and a big pad in my team's colour to hammer. Taps are counted here and sent as a running
/// total every `NoodleTug.batchInterval` (and once more at the buzzer), like Whisk Race.
struct NoodleTugView: View {
    let view: NoodleTug.View
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    @State private var taps = 0
    @State private var sent = 0
    @GestureState private var touches: Set<SpatialEventCollection.Event.ID> = []

    private let duration = NoodleTug.seconds

    var body: some View {
        let myTeam = view.team(of: me) ?? 0
        let tint = Color(paletteIndex: NoodleTug.teamColors[myTeam])
        let knot = view.knot(me: me, mine: taps)
        VStack(spacing: 14) {
            Label("You're on Team \(NoodleTug.teamNames[myTeam])", systemImage: "person.2.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: NoodleTug.teamColors[myTeam]))
                .padding(.horizontal, AppTheme.Spacing.m)
                .padding(.vertical, AppTheme.Spacing.xs)
                .hudSolid(tint: Color(buttonPaletteIndex: NoodleTug.teamColors[myTeam]))
            HStack(alignment: .top) {
                teamColumn(0)
                Spacer(minLength: 8)
                teamColumn(1)
            }
            noodle(knot: knot)
                .frame(height: 90)
            Text(knot > 0.6 ? "Tomato is winning" : (knot < -0.6 ? "Blueberry is winning" : "Pull"))
                .font(.headline.weight(.bold))
                .foregroundStyle(AppTheme.Ink.secondary)
                .contentTransition(.opacity)
            pad(tint: tint)
        }
        .fontDesign(.rounded)
        .padding(16)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: knot)
        .task { await flushLoop() }
    }

    private func teamColumn(_ team: Int) -> some View {
        let tint = Color(buttonPaletteIndex: NoodleTug.teamColors[team])
        let members = team < view.teams.count ? view.teams[team] : []
        return VStack(alignment: team == 0 ? .leading : .trailing, spacing: 6) {
            Text(NoodleTug.teamNames[team].uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(tint)
            ForEach(members, id: \.self) { id in
                HStack(spacing: 6) {
                    if team == 1 { count(id) }
                    PlayerAvatarView(player: partyPlayer(id, in: players), size: 30, isHighlighted: id == me)
                    if team == 0 { count(id) }
                }
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(10)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .overlay(alignment: team == 0 ? .leading : .trailing) {
            // The team's colour as a band on its outer edge (with the name, so colour is not the only cue).
            Capsule().fill(tint).frame(width: 4).padding(.vertical, 10)
        }
    }

    private func count(_ id: PlayerID) -> some View {
        Text("\(id == me ? max(taps, view.taps(of: id)) : view.taps(of: id))")
            .font(.subheadline.weight(.heavy))
            .monospacedDigit()
            .contentTransition(.numericText())
    }

    /// The noodle across the table with the two team lines; `knot` 1 is over Tomato's (left) line.
    private func noodle(knot: Double) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let reach = w * 0.34
            let shift = -CGFloat(knot) * reach
            ZStack {
                WoodSurface(cornerRadius: AppTheme.Radius.tile)
                ForEach(0..<2, id: \.self) { team in
                    Capsule()
                        .fill(Color(buttonPaletteIndex: NoodleTug.teamColors[team]))
                        .frame(width: 5, height: h * 0.8)
                        .position(x: w / 2 + (team == 0 ? -reach : reach), y: h / 2)
                }
                Path { path in
                    let steps = 60
                    for i in 0...steps {
                        let x = -w * 0.2 + w * 1.4 * CGFloat(i) / CGFloat(steps)
                        let y = h / 2 + 6 * sin(CGFloat(i) * 0.7)
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(KitchenPalette.butter.color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .shadow(color: AppTheme.Shadow.warm.opacity(0.25), radius: 2, y: 2)
                .offset(x: shift)
                Circle()
                    .fill(KitchenPalette.chalk.color)
                    .overlay { Circle().strokeBorder(AppTheme.Ink.primary, lineWidth: 4) }
                    .frame(width: 30, height: 30)
                    .elevation(.contact)
                    .position(x: w / 2 + shift, y: h / 2)
            }
            .clipShape(.rect(cornerRadius: 18))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(knot > 0 ? "Tomato is pulling ahead" : (knot < 0 ? "Blueberry is pulling ahead" : "Even")))
    }

    private func pad(tint: Color) -> some View {
        MiniPad(fill: Color(buttonPaletteIndex: NoodleTug.teamColors[view.team(of: me) ?? 0]), pressed: !touches.isEmpty) {
            VStack(spacing: 6) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 50, weight: .bold))
                Text("Tap to pull")
                    .font(.title2.weight(.bold))
            }
            .fontDesign(.rounded)
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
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
            .accessibilityLabel(Text("Pull"))
            .accessibilityAction { tap() }
    }

    private func tap() {
        guard clock.elapsed() < duration else { return }
        taps += 1
    }

    private func flushLoop() async {
        while !Task.isCancelled {
            let left = duration - clock.elapsed()
            let wait = left > 0 ? min(NoodleTug.batchInterval, left + 0.005) : NoodleTug.batchInterval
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
