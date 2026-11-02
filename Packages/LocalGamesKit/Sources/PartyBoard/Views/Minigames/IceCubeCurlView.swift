#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Ice Cube Curl: a long table lane (the far end at the top) with the target mark; the power bar swings beside
/// it; tap Slide to send a cube. Everyone's cubes (each carrying its owner's character) show where they stopped.
struct IceCubeCurlView: View {
    let view: IceCubeCurl.View
    let mine: MiniPrivate?
    /// Everyone in the minigame, in seat order.
    let everyone: [PlayerID]
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    @State private var thrown = 0
    @State private var lastThrowAt: Double = 0

    var body: some View {
        let used = max(thrown, mine?.picks.count ?? 0)
        let left = IceCubeCurl.throwsPerPlayer - used
        VStack(spacing: 14) {
            Text(left > 0 ? "Cubes left: \(left)" : "All slid! Best: \(Int((mine?.value ?? 0).rounded())) cm off")
                .font(.title3.weight(.heavy))
            DoneStrip(ids: everyone, done: doneSet, players: players, me: me, labels: progress)
            HStack(spacing: 16) {
                lane
                TimelineView(.animation) { _ in
                    let p = IceCubeCurl.power(at: clock.elapsed())
                    PowerBar(power: left > 0 ? p : 0, target: view.target)
                }
                .frame(width: 54)
            }
            .frame(maxHeight: .infinity)
            Button {
                let at = clock.elapsed()
                guard left > 0, at >= lastThrowAt else { return }
                lastThrowAt = at
                send(.mark(used, t: at))
                thrown = used + 1
            } label: {
                Label("Slide!", systemImage: "cube.fill")
                    .font(.system(size: 28, weight: .black))
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
            .buttonStyle(.glassProminent)
            .tint(Color(paletteIndex: 1))
            .disabled(left <= 0)
        }
        .fontDesign(.rounded)
        .padding(16)
        .sensoryFeedback(.impact(weight: .medium), trigger: thrown)
    }

    private var lane: some View {
        GeometryReader { geo in
            let h = geo.size.height, w = geo.size.width
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 18)
                    .fill(LinearGradient(colors: [PartyColors.tableLight, PartyColors.tableDark], startPoint: .top, endPoint: .bottom))
                // Target mark.
                Capsule()
                    .fill(Color(paletteIndex: 0))
                    .frame(width: w * 0.8, height: 6)
                    .overlay { Circle().strokeBorder(Color(paletteIndex: 0), lineWidth: 4).frame(width: 44, height: 44) }
                    .offset(y: -CGFloat(view.target) * (h - 30) - 12)
                ForEach(Array(view.slides.enumerated()), id: \.offset) { index, slide in
                    let player = partyPlayer(slide.player, in: players)
                    RoundedRectangle(cornerRadius: 7)
                        .fill(LinearGradient(colors: [.white.opacity(0.95), Color(red: 0.8, green: 0.92, blue: 1).opacity(0.85)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color(player: player), lineWidth: 2.5) }
                        .overlay { PlayerAvatarView(player: player, size: 22) }
                        .frame(width: 30, height: 30)
                        .offset(x: CGFloat((index % 5) - 2) * 20, y: -CGFloat(slide.at) * (h - 30) - 2)
                        .shadow(color: slide.player == me ? Color(player: player) : .clear, radius: 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 1.1), value: view.slides.count)
        }
    }

    private func slides(_ id: PlayerID) -> Int { view.slides.filter { $0.player == id }.count }

    /// Everyone who has slid both cubes.
    private var doneSet: Set<PlayerID> {
        Set(everyone.filter { slides($0) >= IceCubeCurl.throwsPerPlayer })
    }

    private var progress: [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for id in everyone { out[id] = "\(slides(id))/\(IceCubeCurl.throwsPerPlayer)" }
        return out
    }
}

/// The swinging power bar with the target level marked.
struct PowerBar: View {
    let power: Double
    let target: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Capsule().fill(.black.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [Color(paletteIndex: 2), Color(paletteIndex: 3), Color(paletteIndex: 0)],
                                         startPoint: .bottom, endPoint: .top))
                    .frame(height: max(8, geo.size.height * CGFloat(power)))
                Rectangle()
                    .fill(.white)
                    .frame(height: 3)
                    .offset(y: -geo.size.height * CGFloat(target))
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
