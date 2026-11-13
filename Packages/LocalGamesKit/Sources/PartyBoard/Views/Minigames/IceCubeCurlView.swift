#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Ice Cube Curl: a long wooden lane (the far end at the top) with a terracotta target line; the power bar swings
/// beside it; tap Slide to send a cube. Everyone's cubes (each carrying its owner's character, rimmed in their
/// deep colour) show where they stopped.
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
            MiniHeadline(left > 0 ? "Cubes left: \(left)" : "All slid. Best: \(Int((mine?.value ?? 0).rounded())) cm off")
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
                Label("Slide", systemImage: "cube.fill")
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .frame(maxWidth: .infinity, minHeight: 68)
            }
            .buttonStyle(.bigPrimary(tint: myDeepColour(me, in: players)))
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
                WoodSurface(cornerRadius: AppTheme.Radius.tile)
                // Target mark: a chalk-edged terracotta line with a ring in the middle.
                Capsule()
                    .fill(AppTheme.Accent.terracotta)
                    .frame(width: w * 0.8, height: 6)
                    .overlay {
                        Circle()
                            .strokeBorder(AppTheme.Accent.terracotta, lineWidth: 4)
                            .background(KitchenPalette.chalk.color.opacity(0.35), in: .circle)
                            .frame(width: 44, height: 44)
                    }
                    .offset(y: -CGFloat(view.target) * (h - 30) - 12)
                ForEach(Array(view.slides.enumerated()), id: \.offset) { index, slide in
                    let player = partyPlayer(slide.player, in: players)
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(LinearGradient(colors: [KitchenPalette.chalk.color, MiniPalette.ice.color],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color(buttonPaletteIndex: player.colorIndex), lineWidth: slide.player == me ? 3 : 2)
                        }
                        .overlay { PlayerAvatarView(player: player, size: 22) }
                        .frame(width: 30, height: 30)
                        .elevation(.contact)
                        .offset(x: CGFloat((index % 5) - 2) * 20, y: -CGFloat(slide.at) * (h - 30) - 2)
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
                Capsule()
                    .fill(AppTheme.Surface.oat)
                    .overlay { Capsule().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
                Capsule()
                    .fill(LinearGradient(colors: [AppTheme.Accent.sage, PartyColors.gold, AppTheme.Accent.tomato],
                                         startPoint: .bottom, endPoint: .top))
                    .frame(height: max(8, geo.size.height * CGFloat(power)))
                    .padding(3)
                Capsule()
                    .fill(AppTheme.Ink.primary)
                    .frame(height: 3)
                    .padding(.horizontal, -4)
                    .offset(y: -geo.size.height * CGFloat(target))
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
